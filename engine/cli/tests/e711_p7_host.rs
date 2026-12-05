//! Acceptance tests of card E711: the loopback host of the Simulator, with
//! its stand-in `claude` (CONTRACTS-7.md 16.1). The example `p7_host` runs as
//! a process; the `bastion` tool and a device built by hand from the builders
//! of `bastion_net::keys` speak to it. The keys are those of the vectors.
//!
//! The tests build the example themselves (`cargo build` once for the test
//! binary), take a port that the system picks (`--port 0`) and pass
//! `--with-parent`, so a test that is killed leaves nothing behind. A test
//! holds the write end of the standard input of the example, which is what
//! `--with-parent` watches.

use std::collections::BTreeSet;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, ExitStatus, Output, Stdio};
use std::sync::Once;
use std::time::{Duration, Instant};

use bastion_core::BUILD;
use bastion_net::carrier::{CarrierRx, CarrierTx};
use bastion_net::client::{Client, Credentials, Incoming, WsClientRx, WsClientTx, dial_ws};
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_net::keys::{self, HostKey, PendingFields};
use bastion_protocol::ids::{StreamName, new_id};
use bastion_protocol::message::{HostFrame, decode_host, encode_client};
use bastion_protocol::pb;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::host_message::Body as FromHost;
use prost::bytes::Bytes;
use serde_json::Value;

const TOOL: &str = env!("CARGO_BIN_EXE_bastion");

/// The first line of the standard output of the example (16.1).
const WARNING: &str = "for tests: anyone on this Mac can pair";

/// How long a test waits for a line of the example, a process to stop, or a
/// message of a connection.
const PATIENCE: Duration = Duration::from_secs(60);

/// Builds the example `p7_host` once for the whole test binary, so
/// `cargo test -p bastion-cli e711_` alone is enough. The output is shown when
/// the build fails.
fn build_example() {
    static BUILD: Once = Once::new();
    BUILD.call_once(|| {
        let cargo = option_env!("CARGO").unwrap_or("cargo");
        let output = Command::new(cargo)
            .args(["build", "-p", "bastion-cli", "--example", "p7_host"])
            .output()
            .expect("cargo runs");
        assert!(
            output.status.success(),
            "building p7_host failed:\n{}\n{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
    });
}

/// The example `p7_host`, built beside the `bastion` binary.
fn example_bin() -> PathBuf {
    build_example();
    let bin = PathBuf::from(TOOL);
    bin.parent()
        .map(|dir| dir.join("examples").join("p7_host"))
        .filter(|path| path.is_file())
        .unwrap_or_else(|| panic!("the example p7_host is not built beside {TOOL}"))
}

/// One run of the example, with the guard that stops it when the test fails.
struct Example {
    child: Option<Child>,
    /// The write end of the standard input of the example: held open for
    /// `--with-parent`, and closed when this `Example` ends.
    _stdin: Option<ChildStdin>,
    root: PathBuf,
    port: u16,
    out: PathBuf,
    err: PathBuf,
}

impl Example {
    /// Starts the example on `root`, with a port that the system picks and a
    /// short approval delay, and waits until it printed its address and its
    /// chat ID.
    fn start(root: &Path) -> Example {
        Example::start_with(root, 0, 200)
    }

    /// Starts the example on `root` and `port` (`0`: the system picks).
    fn start_with(root: &Path, port: u16, approval_delay_ms: u64) -> Example {
        std::fs::create_dir_all(root).expect("the root folder");
        let out = root.join("host.out");
        let err = root.join("host.err");
        let out_file = std::fs::File::create(&out).expect("the output file");
        let err_file = std::fs::File::create(&err).expect("the error file");
        let mut child = Command::new(example_bin())
            .arg("--root")
            .arg(root)
            .arg("--port")
            .arg(port.to_string())
            .arg("--approval-delay-ms")
            .arg(approval_delay_ms.to_string())
            .arg("--with-parent")
            .stdin(Stdio::piped())
            .stdout(Stdio::from(out_file))
            .stderr(Stdio::from(err_file))
            .spawn()
            .expect("p7_host starts");
        let stdin = child.stdin.take();
        let mut example = Example {
            child: Some(child),
            _stdin: stdin,
            root: root.to_path_buf(),
            port,
            out,
            err,
        };
        assert_eq!(example.first_line(), WARNING, "the first line of standard output");
        let address = example.line("listening on ");
        let parsed = address.parse::<SocketAddr>().expect("an address");
        assert!(address.starts_with("127.0.0.1:"), "the address is loopback: {address}");
        example.port = parsed.port();
        example.line("chat ");
        example
    }

    fn out_text(&self) -> String {
        std::fs::read_to_string(&self.out).unwrap_or_default()
    }

    /// The first line of standard output, or a failure when the child ended.
    fn first_line(&mut self) -> String {
        let started = Instant::now();
        loop {
            if let Some(line) = self.out_text().lines().next() {
                return line.to_string();
            }
            if let Some(child) = self.child.as_mut()
                && let Some(status) = child.try_wait().expect("try_wait")
            {
                panic!("p7_host ended before its first line ({status})");
            }
            assert!(started.elapsed() < PATIENCE, "p7_host printed no first line");
            std::thread::sleep(Duration::from_millis(30));
        }
    }

    /// The value of the first line of standard output that starts with
    /// `prefix`.
    fn line(&mut self, prefix: &str) -> String {
        let text = self.wait_for_line(prefix);
        text.lines()
            .find(|line| line.starts_with(prefix))
            .map(|line| line[prefix.len()..].trim().to_string())
            .unwrap_or_else(|| panic!("no line \"{prefix}\" in {}", self.out.display()))
    }

    fn wait_for_line(&mut self, prefix: &str) -> String {
        let started = Instant::now();
        loop {
            let text = self.out_text();
            if text.lines().any(|line| line.starts_with(prefix)) {
                return text;
            }
            if let Some(child) = self.child.as_mut()
                && let Some(status) = child.try_wait().expect("try_wait")
            {
                panic!(
                    "p7_host ended before the line \"{prefix}\" ({status})\nstderr:\n{}",
                    std::fs::read_to_string(&self.err).unwrap_or_default()
                );
            }
            assert!(started.elapsed() < PATIENCE, "no line \"{prefix}\" in {}", self.out.display());
            std::thread::sleep(Duration::from_millis(30));
        }
    }

    fn chat(&mut self) -> String {
        self.line("chat ")
    }

    fn socket(&self) -> PathBuf {
        self.root.join("state/bastiond.sock")
    }

    fn pid(&self) -> u32 {
        self.child.as_ref().expect("a child").id()
    }

    /// Sends `signal` to the example and waits for its end.
    fn signal_and_wait(&mut self, signal: &str) -> ExitStatus {
        let status = Command::new("kill")
            .arg(signal)
            .arg(self.pid().to_string())
            .status()
            .expect("kill runs");
        assert!(status.success(), "kill -{signal} failed");
        self.wait_exit(PATIENCE)
    }

    fn wait_exit(&mut self, patience: Duration) -> ExitStatus {
        let started = Instant::now();
        loop {
            let child = self.child.as_mut().expect("a child");
            if let Some(status) = child.try_wait().expect("try_wait") {
                self.child = None;
                self._stdin = None;
                return status;
            }
            assert!(started.elapsed() < patience, "p7_host did not end");
            std::thread::sleep(Duration::from_millis(30));
        }
    }

    fn stop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
        self._stdin = None;
    }
}

impl Drop for Example {
    fn drop(&mut self) {
        if self.child.is_some() {
            // The test failed (or ended without stopping): show the cause.
            eprintln!(
                "--- p7_host stderr ({}) ---\n{}\n--- p7_host stdout ---\n{}",
                self.err.display(),
                std::fs::read_to_string(&self.err).unwrap_or_default(),
                self.out_text()
            );
            self.stop();
        }
    }
}

/// One run of the `bastion` tool against the root of an example. It has a
/// time limit, so a stuck tool fails the test instead of hanging it.
fn tool(root: &Path, args: &[&str]) -> Output {
    let mut child = Command::new(TOOL)
        .arg("--root")
        .arg(root)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("the tool runs");
    let started = Instant::now();
    loop {
        match child.try_wait().expect("try_wait") {
            Some(_) => return child.wait_with_output().expect("the output"),
            None => {
                assert!(started.elapsed() < PATIENCE, "bastion {args:?} did not end");
                std::thread::sleep(Duration::from_millis(20));
            }
        }
    }
}

fn tool_ok(root: &Path, args: &[&str]) -> String {
    let output = tool(root, args);
    assert!(
        output.status.success(),
        "bastion {args:?}: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).expect("utf-8")
}

// ----------------------------------------------------------------- vectors

fn unhex(text: &str) -> Vec<u8> {
    assert!(text.len().is_multiple_of(2), "an even hex string");
    (0..text.len() / 2)
        .map(|i| u8::from_str_radix(&text[i * 2..i * 2 + 2], 16).expect("hex"))
        .collect()
}

fn vectors() -> Value {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/keys/vectors.json");
    let text = std::fs::read_to_string(path).expect("the vectors");
    serde_json::from_str(&text).expect("the vectors are JSON")
}

/// The device of the vectors: a key, an ID, a name and a kind.
struct Phone {
    device_id: String,
    key: HostKey,
    name: String,
    kind: i32,
    client_nonce: Vec<u8>,
}

impl Phone {
    fn of_vectors() -> Phone {
        let v = vectors();
        let key = HostKey::from_pkcs8(&unhex(v["device"]["pkcs8"].as_str().expect("pkcs8"))).expect("the device key");
        Phone {
            device_id: v["device_id"].as_str().expect("device_id").to_string(),
            key,
            name: v["name"].as_str().expect("name").to_string(),
            kind: v["kind"].as_i64().expect("kind") as i32,
            client_nonce: keys::nonce().to_vec(),
        }
    }

    fn public_key(&self) -> Vec<u8> {
        self.key.public_key()
    }

    /// The `pair_request` of this device for `code` (4.3).
    fn request(&self, code: &str) -> pb::PairRequest {
        let input =
            keys::request_input(&self.device_id, self.kind, &self.public_key(), &self.client_nonce, &self.name).expect("the request input");
        let proof = keys::hmac(&keys::pair_key(code), &input);
        pb::PairRequest {
            protocol: 2,
            protocol_min: 2,
            build: BUILD.to_string(),
            device_id: self.device_id.clone(),
            name: self.name.clone(),
            kind: self.kind,
            public_key: self.public_key(),
            client_nonce: self.client_nonce.clone(),
            proof: proof.to_vec(),
        }
    }

    /// True when the proof of `pending` holds with the pair key of `code`.
    fn pending_holds(&self, code: &str, pending: &pb::PairPending) -> bool {
        let fields = PendingFields {
            host_id: &pending.host_id,
            host_key: &pending.host_key,
            device_id: &self.device_id,
            device_key: &self.public_key(),
            client_nonce: &self.client_nonce,
            host_nonce: &pending.host_nonce,
            expires_ms: pending.expires_ms,
            addresses: &pending.addresses,
            host_name: &pending.host_name,
        };
        let input = keys::pending_input(&fields).expect("the pending input");
        keys::hmac_verify(&keys::pair_key(code), &input, &pending.proof)
    }

    /// True when `result` is signed with the host key of `pending` (4.4).
    fn result_holds(&self, pending: &pb::PairPending, result: &pb::PairResult) -> bool {
        let input = keys::result_input(
            &pending.host_id,
            &self.device_id,
            &self.public_key(),
            &self.client_nonce,
            &pending.host_nonce,
            result.outcome,
        )
        .expect("the result input");
        keys::verify(&pending.host_key, &input, &result.signature)
    }

    /// A keyed `hello` with a fresh nonce, and that nonce (3.2).
    fn hello(&self) -> (pb::Hello, Vec<u8>) {
        let nonce = keys::nonce().to_vec();
        let hello = pb::Hello {
            protocol: 2,
            protocol_min: 2,
            build: BUILD.to_string(),
            session_id: new_id(),
            client_nonce: nonce.clone(),
            ..Default::default()
        };
        (hello, nonce)
    }

    /// True when the host proof of `challenge` verifies with the pinned key
    /// (3.2 device rule 2).
    fn challenge_holds(&self, nonce: &[u8], challenge: &pb::KeyChallenge, host_key: &[u8]) -> bool {
        let input =
            keys::host_proof_input(&challenge.host_id, nonce, &challenge.host_nonce, &challenge.addresses).expect("the host proof input");
        keys::verify(host_key, &input, &challenge.signature)
    }

    /// The `key_proof` of this device for `challenge` and the hello's nonce.
    fn key_proof(&self, nonce: &[u8], challenge: &pb::KeyChallenge) -> pb::KeyProof {
        let input = keys::device_proof_input(
            &challenge.host_id,
            &challenge.host_key,
            &self.device_id,
            nonce,
            &challenge.host_nonce,
        )
        .expect("the device proof input");
        pb::KeyProof {
            device_id: self.device_id.clone(),
            signature: self.key.sign(&input).expect("a signature").to_vec(),
            resume: Vec::new(),
        }
    }
}

// ----------------------------------------------------------------- the wire

/// A raw WebSocket connection to the loopback listener.
struct Wire {
    rx: WsClientRx,
    tx: WsClientTx,
}

impl Wire {
    async fn connect(port: u16) -> Wire {
        let url = format!("ws://127.0.0.1:{port}/v1/socket");
        let (rx, tx) = dial_ws(&url).await.expect("the WebSocket opens");
        Wire { rx, tx }
    }

    async fn send(&mut self, body: FromClient) {
        let frame = encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes");
        self.tx.send(Bytes::from(frame)).await.expect("the frame is sent");
    }

    /// The next message of the host, within the patience. A closed connection
    /// fails the test.
    async fn message(&mut self) -> FromHost {
        loop {
            let frame = tokio::time::timeout(PATIENCE, self.rx.recv())
                .await
                .expect("a host frame in time")
                .expect("the connection lives")
                .expect("a frame");
            match decode_host(&frame).expect("a host frame") {
                HostFrame::Message(message) => return message.body.expect("a body"),
                HostFrame::Output { .. } => {}
            }
        }
    }
}

// ------------------------------------------------------------- the pairing

/// The code of the `pair new` output, in its grouped form, read back.
fn parse_code(out: &str) -> String {
    let line = out.lines().find(|line| line.contains("Code:")).expect("a code line");
    let grouped = line.split_whitespace().nth(1).expect("the grouped code");
    keys::read_code(grouped).expect("a code")
}

/// Pairs `phone` with the example: `pair new`, the request, `pair list` shows
/// the asker, `pair allow`, and the signed `ALLOWED`. Gives the proven
/// `pair_pending`, whose `host_key` is the key to pin.
async fn pair_and_allow(host: &Example, phone: &Phone) -> pb::PairPending {
    let new = tool_ok(&host.root, &["pair", "new"]);
    assert!(new.contains("bastion://"), "pair new gives a link: {new}");
    let code = parse_code(&new);
    let mut wire = Wire::connect(host.port).await;
    wire.send(FromClient::PairRequest(phone.request(&code))).await;
    let pending = match wire.message().await {
        FromHost::PairPending(pending) => pending,
        other => panic!("not a pair_pending: {other:?}"),
    };
    assert_eq!(pending.protocol, 2);
    assert_eq!(pending.host_nonce.len(), 32);
    assert!(
        pending.addresses.contains(&vec![127, 0, 0, 1]),
        "the pending addresses hold loopback: {:?}",
        pending.addresses
    );
    assert!(phone.pending_holds(&code, &pending), "the pending proof holds");
    let listed = tool_ok(&host.root, &["pair", "list"]);
    assert!(listed.contains(&phone.device_id), "pair list shows the asker: {listed}");
    tool_ok(&host.root, &["pair", "allow", &phone.device_id[..8]]);
    let result = match wire.message().await {
        FromHost::PairResult(result) => result,
        other => panic!("not a pair_result: {other:?}"),
    };
    assert_eq!(result.outcome, pb::PairOutcome::Allowed as i32);
    assert!(phone.result_holds(&pending, &result), "the result is signed with the pinned key");
    pending
}

/// The keyed handshake of `phone`: a `hello`, the challenge, the proof, and
/// `welcome` with protocol 2 (3.2). Every key is checked against the pinned
/// `pending`.
async fn keyed_connect(host: &Example, phone: &Phone, pending: &pb::PairPending) {
    let mut wire = Wire::connect(host.port).await;
    let (hello, nonce) = phone.hello();
    wire.send(FromClient::Hello(hello)).await;
    let challenge = match wire.message().await {
        FromHost::KeyChallenge(challenge) => challenge,
        other => panic!("not a key_challenge: {other:?}"),
    };
    assert_eq!(challenge.host_key, pending.host_key, "the challenge key is the pinned key");
    assert_eq!(challenge.host_id, pending.host_id, "the challenge host ID is the pinned one");
    assert!(
        challenge.addresses.contains(&vec![127, 0, 0, 1]),
        "the challenge addresses hold loopback: {:?}",
        challenge.addresses
    );
    assert!(
        phone.challenge_holds(&nonce, &challenge, &pending.host_key),
        "the host proof verifies with the pinned key"
    );
    wire.send(FromClient::KeyProof(phone.key_proof(&nonce, &challenge))).await;
    let welcome = match wire.message().await {
        FromHost::Welcome(welcome) => welcome,
        other => panic!("not a welcome: {other:?}"),
    };
    assert_eq!(welcome.protocol, 2);
    assert_eq!(welcome.host_id, pending.host_id, "the welcome host ID is the pinned one");
}

/// The fingerprint that `bastion doctor` gives for the host key of `root`.
fn doctor_fingerprint(root: &Path) -> String {
    let output = tool(root, &["doctor"]);
    let text = String::from_utf8_lossy(&output.stdout);
    let line = text.lines().find(|line| line.contains("fingerprint ")).expect("a fingerprint line");
    line.rsplit(' ').next().expect("the fingerprint").trim().to_string()
}

// ------------------------------------------------------------- the chat

/// A local-socket client subscribed to the chat of the example, and the chat
/// ID.
async fn chat_client(host: &mut Example) -> (Client, String) {
    let chat_id = host.chat();
    let token = std::fs::read_to_string(host.root.join("state/cli.token"))
        .expect("the cli token")
        .trim()
        .to_string();
    let credentials = Credentials {
        device_id: CLI_DEVICE_ID.to_string(),
        token,
        build: BUILD.to_string(),
    };
    let mut client = Client::connect_local(&host.socket(), &credentials)
        .await
        .expect("the tool device connects");
    client
        .subscribe(SESSION, &StreamName::Session(chat_id.clone()), None)
        .await
        .expect("subscribes to the chat");
    (client, chat_id)
}

const SESSION: u16 = 1;

async fn send_prompt(client: &mut Client, chat_id: &str) -> String {
    let prompt_id = new_id();
    let sent = client
        .command(Body::SendPrompt(pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: prompt_id.clone(),
            blocks: vec![pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text("hello p7".to_string())),
            }],
        }))
        .await
        .expect("the prompt is accepted");
    assert!(matches!(sent.result, Some(pb::command_result::Result::Prompt(_))), "{sent:?}");
    prompt_id
}

/// Waits for the one `approval_requested` for `Bash` with the stand-in's
/// command, and gives its request ID. A `turn_completed` before the approval
/// fails the test (the stand-in must wait for the answer).
async fn wait_approval(client: &mut Client, handle: u16) -> String {
    let started = Instant::now();
    loop {
        let incoming = tokio::time::timeout(PATIENCE, client.next())
            .await
            .expect("an event in time")
            .expect("the connection lives")
            .expect("a message");
        if let Incoming::Message(pb::HostMessage {
            body: Some(FromHost::SessionEvent(event)),
        }) = incoming
            && event.handle == u32::from(handle)
            && let Some(agent_event) = event.event
        {
            match agent_event.body {
                Some(pb::agent_event::Body::TurnCompleted(_)) => {
                    panic!("the turn completed before the approval was answered")
                }
                Some(pb::agent_event::Body::ApprovalRequested(requested)) => {
                    assert_eq!(requested.tool_name, "Bash");
                    assert!(
                        requested.input_json.contains("echo bastion-p7"),
                        "the command of the approval: {}",
                        requested.input_json
                    );
                    return requested.request_id;
                }
                _ => {}
            }
        }
        assert!(started.elapsed() < PATIENCE, "no approval_requested in time");
    }
}

async fn answer_allow_once(client: &mut Client, chat_id: &str, request_id: &str) {
    client
        .command(Body::AnswerApproval(pb::AnswerApproval {
            chat_id: chat_id.to_string(),
            request_id: request_id.to_string(),
            decision: pb::ApprovalOption::AllowOnce as i32,
            message: String::new(),
            choice_id: String::new(),
        }))
        .await
        .expect("the approval is answered");
}

/// Waits for the end of the turn.
async fn wait_turn_completed(client: &mut Client, handle: u16) {
    let started = Instant::now();
    loop {
        let incoming = tokio::time::timeout(PATIENCE, client.next())
            .await
            .expect("an event in time")
            .expect("the connection lives")
            .expect("a message");
        if let Incoming::Message(pb::HostMessage {
            body: Some(FromHost::SessionEvent(event)),
        }) = incoming
            && event.handle == u32::from(handle)
            && matches!(
                event.event,
                Some(pb::AgentEvent {
                    body: Some(pb::agent_event::Body::TurnCompleted(_)),
                    ..
                })
            )
        {
            return;
        }
        assert!(started.elapsed() < PATIENCE, "the turn did not complete");
    }
}

// ------------------------------------------------------------------ the tests

/// 16.1: `pair new`, a pairing from a device with the keys of the vectors,
/// `pair list`, `pair allow`, the signed `ALLOWED`, a keyed `welcome` with
/// protocol 2, and the device as a keyed phone. The host key of the proven
/// `pair_pending` is pinned: it signs `pair_result` and the challenge, and its
/// fingerprint is the one of `bastion doctor`.
#[tokio::test(flavor = "multi_thread")]
async fn e711_loopback_host_pairs() {
    let dir = tempfile::Builder::new().prefix("pw711-").tempdir_in("/tmp").expect("temp dir");
    let root = dir.path().join("root");
    let phone = Phone::of_vectors();
    let host = Example::start(&root);

    let pending = pair_and_allow(&host, &phone).await;
    // The key of the proven `pair_pending` is the key of the root.
    let doctor = doctor_fingerprint(&root);
    assert_eq!(
        doctor,
        keys::fingerprint(&pending.host_key),
        "the fingerprint of `bastion doctor` is the pinned key's"
    );
    keyed_connect(&host, &phone, &pending).await;

    let tokens = tool_ok(&root, &["token", "list"]);
    let line = tokens
        .lines()
        .find(|line| line.starts_with(&phone.device_id))
        .unwrap_or_else(|| panic!("token list holds the device:\n{tokens}"));
    let columns: Vec<&str> = line.split("  ").map(str::trim).collect();
    assert_eq!(columns[2], "key", "a keyed device: {line}");
    assert_eq!(columns[3], "phone", "a phone: {line}");

    let projects = tool_ok(&root, &["project", "list"]);
    assert!(
        projects.lines().any(|line| line.contains("folder")),
        "the project is of kind FOLDER:\n{projects}"
    );
}

/// 16.1: the stand-in asks for one `Bash` approval after each prompt, and
/// waits for the answer each time (the blocker of the first round). Three
/// prompts in a row: three approvals, three different request IDs, and every
/// turn completes only after `ALLOW_ONCE`.
#[tokio::test(flavor = "multi_thread")]
async fn e711_stand_in_asks_for_bash() {
    let dir = tempfile::Builder::new().prefix("pw711-").tempdir_in("/tmp").expect("temp dir");
    let root = dir.path().join("root");
    let mut host = Example::start(&root);
    let (mut client, chat_id) = chat_client(&mut host).await;

    let mut request_ids = BTreeSet::new();
    for _ in 0..3 {
        send_prompt(&mut client, &chat_id).await;
        let request_id = wait_approval(&mut client, SESSION).await;
        assert!(request_ids.insert(request_id.clone()), "the request IDs differ");
        answer_allow_once(&mut client, &chat_id, &request_id).await;
        wait_turn_completed(&mut client, SESSION).await;
    }
    assert_eq!(request_ids.len(), 3);
}

/// 16.1: with `--approval-delay-ms 1500`, the stand-in waits at least that
/// long before it asks.
#[tokio::test(flavor = "multi_thread")]
async fn e711_approval_delay_is_respected() {
    let dir = tempfile::Builder::new().prefix("pw711-").tempdir_in("/tmp").expect("temp dir");
    let root = dir.path().join("root");
    let mut host = Example::start_with(&root, 0, 1500);
    let (mut client, chat_id) = chat_client(&mut host).await;

    let started = Instant::now();
    send_prompt(&mut client, &chat_id).await;
    let request_id = wait_approval(&mut client, SESSION).await;
    assert!(
        started.elapsed() >= Duration::from_millis(1500),
        "the approval came after {:?}",
        started.elapsed()
    );
    answer_allow_once(&mut client, &chat_id, &request_id).await;
    wait_turn_completed(&mut client, SESSION).await;
}

/// 16.1: the host key stays across a restart of the example, the same chat is
/// kept, and the paired device connects again with the same pinned key.
#[tokio::test(flavor = "multi_thread")]
async fn e711_the_host_key_stays_across_a_restart() {
    let dir = tempfile::Builder::new().prefix("pw711-").tempdir_in("/tmp").expect("temp dir");
    let root = dir.path().join("root");
    let phone = Phone::of_vectors();
    let mut host = Example::start(&root);
    let port = host.port;
    let first_chat = host.chat();
    let first = pair_and_allow(&host, &phone).await;
    let key_file = root.join("state/host_key.p8");
    let before = std::fs::read(&key_file).expect("the host key file");
    host.stop();

    let mut host = Example::start_with(&root, port, 200);
    assert_eq!(host.chat(), first_chat, "the same chat is kept");
    assert_eq!(
        std::fs::read(&key_file).expect("the host key file"),
        before,
        "the key file is the same"
    );
    // The same pinned key is the key of the restarted host.
    assert_eq!(
        doctor_fingerprint(&root),
        keys::fingerprint(&first.host_key),
        "the restarted host has the pinned key"
    );
    keyed_connect(&host, &phone, &first).await;
}

/// 16.1 and `bastiond`: a second `p7_host` on a live root stops with a clear
/// text and changes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e711_second_host_on_a_live_root_stops() {
    let dir = tempfile::Builder::new().prefix("pw711-").tempdir_in("/tmp").expect("temp dir");
    let root = dir.path().join("root");
    let _host = Example::start(&root);
    let settings = std::fs::read(root.join("state/settings.json")).expect("the settings");
    let claude = std::fs::read(root.join("claude")).expect("the stand-in");

    let second = Command::new(example_bin())
        .args(["--root"])
        .arg(&root)
        .args(["--port", "0", "--with-parent"])
        .stdin(Stdio::null())
        .output()
        .expect("the second p7_host runs");
    assert!(!second.status.success(), "the second host must fail");
    let stderr = String::from_utf8_lossy(&second.stderr);
    assert!(
        stderr.contains("another engine runs on the root"),
        "the second host says why it stops:\n{stderr}"
    );
    assert_eq!(std::fs::read(root.join("state/settings.json")).expect("the settings"), settings);
    assert_eq!(std::fs::read(root.join("claude")).expect("the stand-in"), claude);
    tool_ok(&root, &["chat", "list"]);
}

/// 16.1: SIGTERM stops the example cleanly: exit 0, no socket file, and no
/// process of the stand-in left.
#[tokio::test(flavor = "multi_thread")]
async fn e711_sigterm_stops_cleanly() {
    let dir = tempfile::Builder::new().prefix("pw711-").tempdir_in("/tmp").expect("temp dir");
    let root = dir.path().join("root");
    let mut host = Example::start(&root);
    // Start an agent, so a stand-in runs while the signal comes.
    let (mut client, chat_id) = chat_client(&mut host).await;
    send_prompt(&mut client, &chat_id).await;
    let _ = wait_approval(&mut client, SESSION).await;

    let status = host.signal_and_wait("-TERM");
    assert!(status.success(), "SIGTERM ends with success: {status}");
    assert!(!host.socket().exists(), "the socket file is gone");
    // No process of this root is left (the example, its stand-in and the
    // replay all name the root in their arguments).
    let left = wait_no_process(&root, Duration::from_secs(5));
    assert!(left.is_empty(), "a process of the root is left:\n{left}");
}

/// Waits until `pgrep -f <root>` finds nothing, and gives what it found last.
fn wait_no_process(root: &Path, patience: Duration) -> String {
    let pattern = root.display().to_string();
    let started = Instant::now();
    loop {
        let pgrep = Command::new("pgrep").args(["-f", &pattern]).output().expect("pgrep runs");
        let text = String::from_utf8_lossy(&pgrep.stdout).trim().to_string();
        if text.is_empty() || started.elapsed() >= patience {
            return text;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

/// 16.1 (D72): the stand-in fixture differs from `allow.*` only in the tool
/// and its input. The comparison is line by line and allows only those.
#[test]
fn e711_fixture_is_the_recipe() {
    let base = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures");
    let allow = read_jsonl(&format!("{base}/claude-stream/allow.frames.jsonl"));
    let p7 = read_jsonl(&format!("{base}/p7/bash-approval.frames.jsonl"));
    assert_eq!(allow.len(), p7.len(), "the same number of frames");
    let allowed = [
        "event/content_block/name",
        "event/content_block/input",
        "event/delta/partial_json",
        "message/content[0]/name",
        "message/content[0]/input",
        "request/display_name",
        "request/tool_name",
        "request/input",
        "message/content[0]/content",
        "tool_use_result",
    ];
    let mut changed = 0;
    for (i, (a, b)) in allow.iter().zip(&p7).enumerate() {
        assert_eq!(a["n"], b["n"], "frame {i} has the same number");
        let mut paths = Vec::new();
        diff_paths(&a["json"], &b["json"], "", &mut paths);
        for path in &paths {
            assert!(
                allowed.iter().any(|prefix| path.starts_with(prefix)),
                "frame {i} differs at {path}, which is not the tool or its input"
            );
        }
        changed += paths.len();
    }
    assert!(changed > 0, "the fixture is a copy, not the recipe");

    // The sent lines: only the prompt stays (undo), the answer carries the
    // Bash input.
    let allow_sent = read_jsonl(&format!("{base}/claude-stream/allow.sent.jsonl"));
    let p7_sent = read_jsonl(&format!("{base}/p7/bash-approval.sent.jsonl"));
    assert_eq!(allow_sent.len(), p7_sent.len());
    for (i, (a, b)) in allow_sent.iter().zip(&p7_sent).enumerate() {
        let (mut a_out, mut b_out) = (a.clone(), b.clone());
        let a_line = a_out["line"].take();
        let b_line = b_out["line"].take();
        assert_eq!(a_out, b_out, "sent line {i} holds the same step and time");
        if i == 2 {
            let a_inner: Value = serde_json::from_str(a_line.as_str().expect("a line")).expect("JSON");
            let b_inner: Value = serde_json::from_str(b_line.as_str().expect("a line")).expect("JSON");
            let mut paths = Vec::new();
            diff_paths(&a_inner, &b_inner, "", &mut paths);
            for path in &paths {
                assert!(path.starts_with("response/response/updatedInput"), "sent line 2 differs at {path}");
            }
        } else {
            assert_eq!(a_line, b_line, "sent line {i} is the same");
        }
    }

    // The result file is a copy.
    let allow_result = std::fs::read(format!("{base}/claude-stream/allow.result.json")).expect("the result");
    let p7_result = std::fs::read(format!("{base}/p7/bash-approval.result.json")).expect("the result");
    let allow_result: Value = serde_json::from_slice(&allow_result).expect("JSON");
    let p7_result: Value = serde_json::from_slice(&p7_result).expect("JSON");
    assert_eq!(allow_result, p7_result, "the result file is a copy");
}

fn read_jsonl(path: &str) -> Vec<Value> {
    let text = std::fs::read_to_string(path).expect("the fixture");
    text.lines()
        .filter(|line| !line.trim().is_empty())
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

/// The paths at which `a` and `b` differ, as `key/sub` with `[i]` for an
/// array element.
fn diff_paths(a: &Value, b: &Value, path: &str, out: &mut Vec<String>) {
    match (a, b) {
        (Value::Object(ma), Value::Object(mb)) => {
            let keys: BTreeSet<&String> = ma.keys().chain(mb.keys()).collect();
            for key in keys {
                let child = if path.is_empty() { key.clone() } else { format!("{path}/{key}") };
                match (ma.get(key), mb.get(key)) {
                    (Some(x), Some(y)) => diff_paths(x, y, &child, out),
                    _ => out.push(child),
                }
            }
        }
        (Value::Array(xa), Value::Array(xb)) => {
            if xa.len() != xb.len() {
                out.push(path.to_string());
                return;
            }
            for (i, (x, y)) in xa.iter().zip(xb).enumerate() {
                diff_paths(x, y, &format!("{path}[{i}]"), out);
            }
        }
        _ if a != b => out.push(path.to_string()),
        _ => {}
    }
}
