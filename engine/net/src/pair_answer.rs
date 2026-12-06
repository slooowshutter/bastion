//! Card E716 (lead). The commands of an approver: `begin_pairing`,
//! `end_pairing` and `answer_pair`, the pair link, and the expiry task.
//! CONTRACTS-7.md sections 4.2, 4.5, 5.1 and 8.1.
//!
//! They run in the connection layer, before the upper engine (8.1, D24):
//! `conn.rs` sends them here after the version check of `version.rs` (a
//! connection of version 1 got `INVALID_ARGUMENT` "This command needs
//! protocol 2." already). None is stored for a repeated `command_id`.

use std::time::Duration;

use bastion_core::EngineError;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_term::registry::{Caller, Registry};

use crate::devices::{DeviceStore, PairedDevice};

const ADD_FROM_MAC: &str = "Add a phone from a Mac.";
const ANSWER_ON_MAC: &str = "Answer pairing requests on your Mac.";

/// The longest sleep of the expiry task. Its timer runs on the monotonic
/// clock, which stops while the Mac sleeps, but `expires_ms` is wall time:
/// without this bound an offer could outlive its end by the length of a
/// sleep of the Mac.
const PAIR_EXPIRY_TICK: Duration = Duration::from_secs(30);

/// Runs one `begin_pairing`, `end_pairing` or `answer_pair` of `caller` and
/// gives its result, with the `command_id` of `command`.
///
/// **The approver** (4.4, 4.5, D30): the local socket (`caller.local`), or
/// a token device: `devices.is_approver(&caller.device_id)` (known, not
/// revoked, no key, a token hash of the right form). Every other caller is
/// not an approver: a keyed device, a revoked device (its connection may
/// still be open, 3.4), an unknown device, an entry with an empty token hash
/// and no key, and any caller when the file cannot be read. The check fails
/// closed. A caller that is not an approver gets
/// `FAILED_PRECONDITION` "Add a phone from a Mac." for `begin_pairing`, and
/// "Answer pairing requests on your Mac." for `end_pairing` and
/// `answer_pair`, and the book is not touched.
///
/// **`begin_pairing`** (4.2): with no listen address
/// (`pair_book().addresses()` empty), `FAILED_PRECONDITION` "<host_name> does
/// not listen on the tailnet, so a phone cannot reach it.". Else
/// `PairBook::begin` with `created_by` = `caller.device_id`, one `info` line
/// "pairing offer made" with the offer ID and `created_by` (never the code,
/// the pair key or the link), and the result `pairing_offer { offer_id,
/// code, link, expires_ms }` with the link of `pair_link`. Each
/// `begin_pairing` makes a new offer, also with a `command_id` seen before
/// (8.1: none of these commands is stored). When
/// `devices.pair_book().claim_expiry_task()` is true, it starts the expiry
/// task: one tokio task with clones of `registry` and `devices`, which waits until the
/// `next_expiry` of the book on the clock of the book (or on
/// `PairBook::changed` when no offer lives, or when the clock or the offer
/// changes, and at least every `PAIR_EXPIRY_TICK`), then calls
/// `PairBook::expire(now, &registry)`; so an offer ends as `EXPIRED` at its
/// `expires_ms` with no other call (3.1, D42).
/// The task reads `next_expiry` and calls `expire` inside
/// `tokio::task::spawn_blocking` (the lock of the book can wait on a file
/// lock, `pairing.rs`).
///
/// **`end_pairing`**: `PairBook::end_pairing`; the result is `done` in every
/// case.
///
/// **`answer_pair`** (4.5): a `decision` that is not `ALLOW` or `DENY`:
/// `INVALID_ARGUMENT`, and the book is not touched. `ALLOW`: in
/// `tokio::task::spawn_blocking`, `PairBook::allow` with a `store` that
/// writes the asker with `DeviceStore::store_paired` (`paired_ms` the `now`
/// given to `allow`, taken from `PairBook::now` inside the blocking call,
/// just before `allow`; `store`
/// calls no method of the book, `approved_by` = `caller.device_id`); a write
/// that fails answers
/// `INTERNAL` with its cause, logged. `DENY`: `PairBook::deny`. The errors of
/// the book are the result as they are (`NOT_FOUND`, `FAILED_PRECONDITION`).
/// One `info` line "pairing allowed" or "pairing denied" with the name, the
/// device ID and the approver. The result is `done`.
pub async fn execute(
    command: pb::Command,
    caller: &Caller,
    host_name: &str,
    devices: &DeviceStore,
    registry: &Registry,
) -> pb::CommandResult {
    let command_id = command.command_id;
    let result = match command.body {
        Some(Body::BeginPairing(_)) => begin(caller, host_name, devices, registry).await,
        Some(Body::EndPairing(end)) => end_pairing(caller, end.offer_id, devices, registry).await,
        Some(Body::AnswerPair(answer)) => answer_pair(caller, answer, devices, registry).await,
        // `conn.rs` sends only the three commands above.
        _ => Err(EngineError::invalid("not a pairing command")),
    };
    pb::CommandResult {
        command_id,
        result: Some(match result {
            Ok(outcome) => outcome,
            Err(error) => Outcome::Error(error.to_pb()),
        }),
    }
}

fn done() -> Outcome {
    Outcome::Done(pb::Done {})
}

/// Runs a call of the book (or of the file) off the async threads.
async fn blocking<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> Result<T, EngineError> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|cause| EngineError::internal("a pairing step did not finish", cause))
}

/// The approver rule of 4.5. It reads the file, so it runs off the async
/// threads; a failed read is no approver.
async fn is_approver(caller: &Caller, devices: &DeviceStore) -> bool {
    if caller.local {
        return true;
    }
    let (devices, device_id) = (devices.clone(), caller.device_id.clone());
    match blocking(move || devices.is_approver(&device_id)).await {
        Ok(approver) => approver,
        Err(error) => {
            tracing::error!(%error, "the approver check failed, the caller is refused");
            false
        }
    }
}

async fn begin(caller: &Caller, host_name: &str, devices: &DeviceStore, registry: &Registry) -> Result<Outcome, EngineError> {
    if !is_approver(caller, devices).await {
        return Err(EngineError::new(pb::ErrorCode::FailedPrecondition, ADD_FROM_MAC));
    }
    let book = devices.pair_book();
    // One read of the listeners for the check and the link, so they agree.
    let listen = book.listen_addresses();
    if listen.is_empty() {
        return Err(EngineError::new(
            pb::ErrorCode::FailedPrecondition,
            format!("{host_name} does not listen on the tailnet, so a phone cannot reach it."),
        ));
    }
    if book.claim_expiry_task() {
        tokio::spawn(expiry_task(devices.clone(), registry.clone()));
    }
    let created_by = caller.device_id.clone();
    let offer = {
        let (devices, registry, created_by) = (devices.clone(), registry.clone(), created_by.clone());
        blocking(move || {
            let book = devices.pair_book();
            book.begin(book.now(), &created_by, &registry)
        })
        .await?
    };
    tracing::info!(offer_id = %offer.offer_id, %created_by, "pairing offer made");
    let link = pair_link(&listen, host_name, &offer.code)
        .ok_or_else(|| EngineError::new(pb::ErrorCode::Internal, "the pair link has no listen address"))?;
    Ok(Outcome::PairingOffer(pb::PairingOffer {
        offer_id: offer.offer_id,
        code: offer.code,
        link,
        expires_ms: offer.expires_ms,
    }))
}

async fn end_pairing(caller: &Caller, offer_id: String, devices: &DeviceStore, registry: &Registry) -> Result<Outcome, EngineError> {
    if !is_approver(caller, devices).await {
        return Err(EngineError::new(pb::ErrorCode::FailedPrecondition, ANSWER_ON_MAC));
    }
    let (devices, registry) = (devices.clone(), registry.clone());
    blocking(move || {
        let book = devices.pair_book();
        book.end_pairing(book.now(), &offer_id, &registry)
    })
    .await?;
    Ok(done())
}

async fn answer_pair(caller: &Caller, answer: pb::AnswerPair, devices: &DeviceStore, registry: &Registry) -> Result<Outcome, EngineError> {
    if !is_approver(caller, devices).await {
        return Err(EngineError::new(pb::ErrorCode::FailedPrecondition, ANSWER_ON_MAC));
    }
    let decision = match pb::PairDecision::try_from(answer.decision) {
        Ok(decision @ (pb::PairDecision::Allow | pb::PairDecision::Deny)) => decision,
        _ => return Err(EngineError::invalid("The decision is not ALLOW or DENY.")),
    };
    let approver = caller.device_id.clone();
    let pb::AnswerPair { offer_id, device_id, .. } = answer;
    let (store, registry) = (devices.clone(), registry.clone());
    let approved_by = approver.clone();
    let asker = blocking(move || {
        // Read here, not before the wait for a blocking thread, so a stale
        // time cannot let an offer that ended be allowed.
        let now = store.pair_book().now();
        match decision {
            pb::PairDecision::Allow => {
                let write = |asker: &crate::pairing::Asker| {
                    store
                        .store_paired(&PairedDevice {
                            device_id: asker.claim.device_id.clone(),
                            name: asker.name.clone(),
                            kind: asker.kind,
                            public_key: asker.claim.public_key.clone(),
                            paired_ms: now,
                            approved_by,
                        })
                        .inspect_err(|error| {
                            tracing::error!(device_id = %asker.claim.device_id, %error, "the paired device could not be stored");
                        })
                };
                store.pair_book().allow(now, &offer_id, &device_id, write, &registry)
            }
            _ => store.pair_book().deny(now, &offer_id, &device_id, &registry),
        }
    })
    .await??;
    let what = match decision {
        pb::PairDecision::Allow => "pairing allowed",
        _ => "pairing denied",
    };
    tracing::info!(name = %asker.name, device_id = %asker.claim.device_id, %approver, "{what}");
    Ok(done())
}

/// The expiry task (3.1, D42): sleeps until the next expiry that the book
/// names, on the clock of the book, and calls `expire`. A change of the book
/// or of its clock wakes it to read both again, and so does each
/// `PAIR_EXPIRY_TICK`: its timer stops while the Mac sleeps, the wall clock
/// of `expires_ms` does not. It ends with the runtime of the engine, or at
/// the next wake after the planned stop began.
async fn expiry_task(devices: DeviceStore, registry: Registry) {
    let book = devices.pair_book();
    loop {
        if registry.is_shutting_down() {
            return;
        }
        // Armed before the read, so a change in between is not missed.
        let changed = book.changed().notified();
        tokio::pin!(changed);
        changed.as_mut().enable();
        let read = devices.clone();
        let (next, now) = match blocking(move || (read.pair_book().next_expiry(), read.pair_book().now())).await {
            Ok(both) => both,
            Err(error) => {
                tracing::error!(%error, "the expiry task cannot read the pairing book, it stops");
                return;
            }
        };
        match next {
            Some(at) if at <= now => {
                let (devices, registry) = (devices.clone(), registry.clone());
                if let Err(error) = blocking(move || {
                    let book = devices.pair_book();
                    book.expire(book.now(), &registry)
                })
                .await
                {
                    tracing::error!(%error, "the expiry task cannot end the pairing offer, it stops");
                    return;
                }
            }
            next => {
                tokio::select! {
                    () = tokio::time::sleep(wait_for(next, now)) => {}
                    () = &mut changed => {}
                }
            }
        }
    }
}

/// How long the expiry task sleeps: until `next`, at most
/// `PAIR_EXPIRY_TICK`; no time when `next` has come.
fn wait_for(next: Option<u64>, now: u64) -> Duration {
    next.map_or(PAIR_EXPIRY_TICK, |at| Duration::from_millis(at.saturating_sub(now)))
        .min(PAIR_EXPIRY_TICK)
}

/// The pair link of 5.1: `bastion://pair?v=1&host=<host>&port=<port>&name=<name>&code=<code>`.
/// `host` is a bare address, never in brackets (5.1 `host`): the first IPv4
/// address of `listen` (`PairBook::listen_addresses`) when it has one, else
/// its first address, an IPv6 address written as `Ipv6Addr` displays it
/// (`fd7a:115c:a1e0::1`); `port` the port of that listener. `name` is the
/// host name with every scalar that the name rule forbids removed (section
/// 1, "Name rule"; U+200C and U+200D stay), then cut to `DEVICE_NAME_MAX`
/// characters, then percent-encoded (every byte but `A-Z a-z 0-9 - . _ ~`);
/// so the phone never finds a broken link because of the host name. `code`
/// the code. `None` when `listen` is empty.
pub fn pair_link(listen: &[std::net::SocketAddr], host_name: &str, code: &str) -> Option<String> {
    let listener = listen.iter().find(|a| a.is_ipv4()).or_else(|| listen.first())?;
    let host = listener.ip();
    let port = listener.port();
    let name = percent_encode(&link_name(host_name));
    Some(format!("bastion://pair?v=1&host={host}&port={port}&name={name}&code={code}"))
}

/// The host name of the link: the name rule of the book (section 1), so the
/// rule has one list.
fn link_name(name: &str) -> String {
    crate::pairing::clean_host_name(name)
}

/// Every byte but `A-Z a-z 0-9 - . _ ~` as `%XX`, upper-case hex.
fn percent_encode(text: &str) -> String {
    let mut out = String::with_capacity(text.len() * 3);
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            out.push(char::from(byte));
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_core::Paths;
    use bastion_core::limits::{DEVICE_NAME_MAX, PAIR_LINK_MAX_BYTES};
    use bastion_term::registry::RegistryOptions;
    use std::net::SocketAddr;

    const CODE: &str = "K7QDM2XR9FTP";

    fn v4() -> SocketAddr {
        "100.64.0.1:7433".parse().expect("v4")
    }

    struct Fixture {
        _dir: tempfile::TempDir,
        devices: DeviceStore,
        registry: Registry,
    }

    async fn fixture() -> Fixture {
        let dir = tempfile::tempdir().expect("temp dir");
        let mut options = RegistryOptions::new(Paths::new(dir.path()));
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry loads");
        let devices = DeviceStore::open(&dir.path().join("devices.json")).expect("the store opens");
        devices.pair_book().set_addresses(vec![v4()]);
        Fixture {
            _dir: dir,
            devices,
            registry,
        }
    }

    fn local() -> Caller {
        Caller {
            device_id: crate::devices::CLI_DEVICE_ID.into(),
            local: true,
            connection: 1,
            peer_pid: None,
        }
    }

    async fn run(f: &Fixture, caller: &Caller, body: Option<Body>) -> pb::CommandResult {
        let command = pb::Command {
            command_id: "c1".into(),
            body,
        };
        execute(command, caller, "home", &f.devices, &f.registry).await
    }

    fn code_of(result: &pb::CommandResult) -> Option<pb::ErrorCode> {
        match &result.result {
            Some(Outcome::Error(e)) => pb::ErrorCode::try_from(e.code).ok(),
            _ => None,
        }
    }

    #[test]
    fn e716_link_takes_the_first_ipv4() {
        let listen: Vec<SocketAddr> = vec![
            "[fd7a:115c:a1e0::1]:1".parse().expect("v6"),
            "100.64.0.2:2".parse().expect("v4"),
            "100.64.0.3:3".parse().expect("v4"),
        ];
        let link = pair_link(&listen, "h", CODE).expect("a link");
        assert_eq!(link, format!("bastion://pair?v=1&host=100.64.0.2&port=2&name=h&code={CODE}"));
    }

    #[test]
    fn e716_link_name_at_its_limit_and_one_past() {
        let at = "b".repeat(DEVICE_NAME_MAX);
        let past = "b".repeat(DEVICE_NAME_MAX + 1);
        let want = format!("bastion://pair?v=1&host=100.64.0.1&port=7433&name={at}&code={CODE}");
        assert_eq!(pair_link(&[v4()], &at, CODE).as_deref(), Some(want.as_str()));
        assert_eq!(pair_link(&[v4()], &past, CODE).as_deref(), Some(want.as_str()));
    }

    #[test]
    fn e716_empty_name_is_host() {
        let link = pair_link(&[v4()], "", CODE).expect("a link");
        assert!(link.contains("&name=host&"), "{link}");
    }

    #[test]
    fn e716_percent_encoding_keeps_only_unreserved() {
        assert_eq!(percent_encode("Az09-._~"), "Az09-._~");
        assert_eq!(percent_encode(" &=?#%+/[]"), "%20%26%3D%3F%23%25%2B%2F%5B%5D");
        assert_eq!(percent_encode("\u{e9}"), "%C3%A9");
    }

    #[test]
    fn e716_longest_link_fits() {
        let v6: SocketAddr = "[ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff]:65535".parse().expect("v6");
        let link = pair_link(&[v6], &"\u{10FFFF}".repeat(DEVICE_NAME_MAX + 1), CODE).expect("a link");
        assert!(link.len() <= PAIR_LINK_MAX_BYTES, "{} bytes", link.len());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e716_not_a_pairing_command_is_invalid() {
        let f = fixture().await;
        for body in [None, Some(Body::ListTerminals(pb::ListTerminals::default()))] {
            let result = run(&f, &local(), body).await;
            assert_eq!(result.command_id, "c1");
            assert_eq!(code_of(&result), Some(pb::ErrorCode::InvalidArgument));
        }
        assert_eq!(f.devices.pair_book().next_expiry(), None);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e716_empty_device_id_is_no_approver() {
        let f = fixture().await;
        let caller = Caller {
            device_id: String::new(),
            local: false,
            connection: 2,
            peer_pid: None,
        };
        let result = run(&f, &caller, Some(Body::BeginPairing(pb::BeginPairing {}))).await;
        assert_eq!(code_of(&result), Some(pb::ErrorCode::FailedPrecondition));
        assert_eq!(f.devices.pair_book().next_expiry(), None);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e716_expiry_task_starts_once() {
        let f = fixture().await;
        let begin = Some(Body::BeginPairing(pb::BeginPairing {}));
        assert!(matches!(
            run(&f, &local(), begin.clone()).await.result,
            Some(Outcome::PairingOffer(_))
        ));
        assert!(!f.devices.pair_book().claim_expiry_task(), "the first begin claimed the task");
        assert!(matches!(run(&f, &local(), begin).await.result, Some(Outcome::PairingOffer(_))));
    }

    fn begin_body() -> Option<Body> {
        Some(Body::BeginPairing(pb::BeginPairing {}))
    }

    fn offer_of(result: pb::CommandResult) -> pb::PairingOffer {
        match result.result {
            Some(Outcome::PairingOffer(offer)) => offer,
            other => panic!("not an offer: {other:?}"),
        }
    }

    /// An asker on the live offer of `code`, made in the book; its device ID.
    fn ask(f: &Fixture, code: &str) -> String {
        use crate::pairing::{Ask, AskAnswer, Claim, PendingParts};
        let device_id = bastion_protocol::ids::new_id();
        let public_key = vec![4u8; 65];
        let client_nonce = vec![7u8; 32];
        let input =
            crate::keys::request_input(&device_id, pb::DeviceKind::Phone as i32, &public_key, &client_nonce, "Phone").expect("an input");
        let proof = crate::keys::hmac(&crate::keys::pair_key(code), &input).to_vec();
        let ask = Ask {
            claim: Claim {
                device_id,
                public_key,
                client_nonce,
                proof,
            },
            name: "Phone".into(),
            kind: pb::DeviceKind::Phone,
            machine: String::new(),
            peer: "100.64.0.9".parse().expect("an IP"),
        };
        let mut host_key = vec![4u8; 65];
        host_key[1] = 9;
        let parts = PendingParts {
            host_id: f.registry.host_id(),
            host_name: "home".into(),
            host_key,
        };
        let book = f.devices.pair_book();
        match book.request(book.now(), &ask, false, &parts, &f.registry) {
            AskAnswer::Waiting { .. } => {}
            other => panic!("not waiting: {other:?}"),
        }
        ask.claim.device_id
    }

    /// 4.4, the review notes of E704: an entry with an empty token hash and
    /// no key (what an older `bastion token` leaves of a keyed device) is no
    /// approver, for any of the three commands.
    #[tokio::test(flavor = "multi_thread")]
    async fn e716_empty_token_entry_cannot_answer() {
        let f = fixture().await;
        let id = "0b9f1c5e-6a1d-4c58-9d0e-2f6f3a7b8c91";
        let file = f._dir.path().join("devices.json");
        let entry = serde_json::json!({"version": 1, "devices": [
            {"device_id": id, "name": "old phone", "token_sha256": "", "revoked": false}
        ]});
        std::fs::write(&file, entry.to_string()).expect("write");
        let caller = Caller {
            device_id: id.into(),
            local: false,
            connection: 3,
            peer_pid: None,
        };
        let refused = run(&f, &caller, begin_body()).await;
        assert_eq!(code_of(&refused), Some(pb::ErrorCode::FailedPrecondition));
        assert_eq!(f.devices.pair_book().next_expiry(), None, "no offer");

        let offer = offer_of(run(&f, &local(), begin_body()).await);
        let asker = ask(&f, &offer.code);
        let allow = Some(Body::AnswerPair(pb::AnswerPair {
            offer_id: offer.offer_id.clone(),
            device_id: asker.clone(),
            decision: pb::PairDecision::Allow as i32,
        }));
        assert_eq!(code_of(&run(&f, &caller, allow).await), Some(pb::ErrorCode::FailedPrecondition));
        let end = Some(Body::EndPairing(pb::EndPairing {
            offer_id: offer.offer_id.clone(),
        }));
        assert_eq!(code_of(&run(&f, &caller, end).await), Some(pb::ErrorCode::FailedPrecondition));
        assert!(!f.devices.is_keyed(&asker), "nothing stored");
        assert_eq!(f.devices.pair_book().next_expiry(), Some(offer.expires_ms), "the offer lives");
    }

    /// Every log line of the thread, as text.
    struct Capture(std::sync::Arc<std::sync::Mutex<String>>);

    struct Line(String);

    impl tracing::field::Visit for Line {
        fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
            self.0.push_str(&format!(" {}={:?}", field.name(), value));
        }
    }

    impl tracing::Subscriber for Capture {
        fn enabled(&self, _: &tracing::Metadata<'_>) -> bool {
            true
        }
        fn new_span(&self, _: &tracing::span::Attributes<'_>) -> tracing::span::Id {
            tracing::span::Id::from_u64(1)
        }
        fn record(&self, _: &tracing::span::Id, _: &tracing::span::Record<'_>) {}
        fn record_follows_from(&self, _: &tracing::span::Id, _: &tracing::span::Id) {}
        fn event(&self, event: &tracing::Event<'_>) {
            let mut line = Line(String::new());
            event.record(&mut line);
            self.0.lock().unwrap_or_else(|p| p.into_inner()).push_str(&(line.0 + "\n"));
        }
        fn enter(&self, _: &tracing::span::Id) {}
        fn exit(&self, _: &tracing::span::Id) {}
    }

    /// 4.5: DENY logs one "pairing denied" line with the name, the device ID
    /// and the approver, and no "pairing allowed" line.
    #[tokio::test(flavor = "current_thread")]
    async fn e716_deny_log_line() {
        let log = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
        let _guard = tracing::subscriber::set_default(Capture(log.clone()));
        let f = fixture().await;
        let offer = offer_of(run(&f, &local(), begin_body()).await);
        let asker = ask(&f, &offer.code);
        let deny = Some(Body::AnswerPair(pb::AnswerPair {
            offer_id: offer.offer_id,
            device_id: asker.clone(),
            decision: pb::PairDecision::Deny as i32,
        }));
        assert!(matches!(run(&f, &local(), deny).await.result, Some(Outcome::Done(_))));
        let text = log.lock().unwrap_or_else(|p| p.into_inner()).clone();
        let lines: Vec<&str> = text.lines().filter(|l| l.contains("pairing denied")).collect();
        assert_eq!(lines.len(), 1, "{text}");
        assert!(
            lines[0].contains(&asker) && lines[0].contains("Phone") && lines[0].contains(crate::devices::CLI_DEVICE_ID),
            "{text}"
        );
        assert!(!text.contains("pairing allowed"), "{text}");
    }

    /// 3.1: after the planned stop began, the expiry task ends at its next
    /// wake and ends no offer.
    #[tokio::test(flavor = "multi_thread")]
    async fn e716_expiry_task_ends_at_stop() {
        let f = fixture().await;
        let offer = offer_of(run(&f, &local(), begin_body()).await);
        f.registry.shutdown().await;
        let later = offer.expires_ms + 1;
        f.devices.pair_book().set_clock(std::sync::Arc::new(move || later));
        tokio::time::sleep(Duration::from_millis(300)).await;
        let devices = f.devices.clone();
        let next = tokio::task::spawn_blocking(move || devices.pair_book().next_expiry())
            .await
            .expect("the read");
        assert_eq!(next, Some(offer.expires_ms), "the task that stopped ended the offer");
    }

    /// The control of `e716_expiry_task_ends_at_stop`: with no stop, the
    /// same steps end the offer.
    #[tokio::test(flavor = "multi_thread")]
    async fn e716_expiry_task_ends_the_offer() {
        let f = fixture().await;
        let offer = offer_of(run(&f, &local(), begin_body()).await);
        let later = offer.expires_ms;
        f.devices.pair_book().set_clock(std::sync::Arc::new(move || later));
        let mut next = Some(offer.expires_ms);
        for _ in 0..100 {
            let devices = f.devices.clone();
            next = tokio::task::spawn_blocking(move || devices.pair_book().next_expiry())
                .await
                .expect("the read");
            if next.is_none() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(next, None, "the offer ended at its expires_ms");
    }

    #[test]
    fn e716_expiry_wait_at_the_tick_and_one_past() {
        let tick = u64::try_from(PAIR_EXPIRY_TICK.as_millis()).expect("ms");
        assert_eq!(wait_for(None, 5), PAIR_EXPIRY_TICK, "no offer");
        assert_eq!(wait_for(Some(5 + tick - 1), 5), Duration::from_millis(tick - 1));
        assert_eq!(wait_for(Some(5 + tick), 5), PAIR_EXPIRY_TICK);
        assert_eq!(wait_for(Some(5 + tick + 1), 5), PAIR_EXPIRY_TICK, "one past the tick");
        assert_eq!(wait_for(Some(5), 5), Duration::ZERO);
        assert_eq!(wait_for(Some(4), 5), Duration::ZERO);
        assert_eq!(PAIR_EXPIRY_TICK, Duration::from_secs(30));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e716_refused_begin_starts_no_task() {
        let f = fixture().await;
        f.devices.pair_book().set_addresses(Vec::new());
        let result = run(&f, &local(), Some(Body::BeginPairing(pb::BeginPairing {}))).await;
        assert_eq!(code_of(&result), Some(pb::ErrorCode::FailedPrecondition));
        assert!(f.devices.pair_book().claim_expiry_task(), "no task was claimed");
    }
}
