//! The inventory session of Claude (CONTRACTS-12.md 9.1): a Claude process
//! started as a chat starts it, that gets `initialize` and control requests,
//! and never a user message. One for each agent entry, account and folder;
//! at most `INVENTORY_SESSIONS_MAX` on a host (the oldest ends for a new
//! one). Its stderr goes to the log as a chat's does (the driver's).

use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use pitwall_agent::claude::driver::{AgentProcess, Output, Spec};
use pitwall_agent::claude::inventory::{Answer, control_request, control_response};
use pitwall_core::limits::INVENTORY_SESSIONS_MAX;
use serde_json::{Value, json};
use tokio::sync::{mpsc, watch};

use super::lock;

/// The name of an inventory session in the log lines of its stderr.
const LABEL: &str = "inventory";

/// One live Claude process of an inventory session.
pub(super) struct Session {
    process: AgentProcess,
    output: mpsc::Receiver<Output>,
    next: u64,
    /// False after its end: the next command starts a new one.
    alive: bool,
    /// True once its slot ended: every request gives up at once.
    ended: watch::Receiver<bool>,
    /// `claude_code_version` of the answer to `initialize`.
    pub(super) version: String,
}

impl Session {
    /// Starts Claude with `spec` for `slot` and sends `initialize`: its
    /// answer must come within `wait`. The error is for the log.
    pub(super) async fn start(spec: &Spec, wait: Duration, slot: &Slot) -> Result<Session, String> {
        let (process, output) = AgentProcess::start(spec, LABEL).map_err(|error| error.message)?;
        slot.set_pid(Some(process.pid()));
        let mut session = Session {
            process,
            output,
            next: 0,
            alive: true,
            ended: slot.ended.subscribe(),
            version: String::new(),
        };
        let failed = match session.ask(json!({ "subtype": "initialize" }), wait).await {
            Ok(Answer::Success(answer)) => {
                session.version = answer["claude_code_version"].as_str().unwrap_or_default().to_string();
                return Ok(session);
            }
            Ok(Answer::Error(error)) => format!("Claude refused initialize: {error}"),
            Err(error) => error,
        };
        session.kill();
        // Its group is gone: an end of the slot signals nothing more.
        slot.set_pid(None);
        Err(failed)
    }

    /// One control request, and its answer within `wait`. Every other line
    /// of Claude is read and dropped. The error (the process ended, no
    /// answer in time, or the session ended) is for the log.
    pub(super) async fn ask(&mut self, request: Value, wait: Duration) -> Result<Answer, String> {
        let gone = || "the inventory session ended".to_string();
        if *self.ended.borrow() {
            self.kill();
            return Err(gone());
        }
        self.next += 1;
        let id = format!("inventory-{}", self.next);
        if let Err(error) = self.process.write_line(&control_request(&id, request)).await {
            self.alive = false;
            return Err(error.message);
        }
        let deadline = tokio::time::Instant::now() + wait;
        loop {
            let next = tokio::select! {
                next = tokio::time::timeout_at(deadline, self.output.recv()) => Some(next),
                _ = self.ended.wait_for(|ended| *ended) => None,
            };
            let Some(next) = next else {
                self.kill();
                return Err(gone());
            };
            match next {
                Err(_) => return Err(format!("Claude did not answer in {} ms", wait.as_millis())),
                Ok(None) | Ok(Some(Output::Exit { .. })) => {
                    self.alive = false;
                    return Err("the Claude process ended".to_string());
                }
                Ok(Some(Output::NotWritten)) => {
                    self.alive = false;
                    return Err("the Claude process does not read its input".to_string());
                }
                Ok(Some(Output::TooLong)) => {}
                Ok(Some(Output::Line(line))) => {
                    if let Some((answered, answer)) = control_response(&line)
                        && answered == id
                    {
                        return Ok(answer);
                    }
                }
            }
        }
    }

    pub(super) fn alive(&self) -> bool {
        self.alive
    }

    pub(super) fn pid(&self) -> u32 {
        self.process.pid()
    }

    /// Ends the process and its group at once. A Claude that ends by itself
    /// runs its `SessionEnd` hooks: an inventory session is no session of
    /// the owner, and a hook of a workspace written meanwhile must not run
    /// (CONTRACTS-5.md 5.10).
    pub(super) fn kill(&mut self) {
        self.alive = false;
        self.process.kill();
    }
}

/// What makes a session one of its own: the agent entry, the account and
/// the folder (9.1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct SessionKey {
    pub(super) agent: String,
    pub(super) account: String,
    pub(super) folder: PathBuf,
}

struct Times {
    /// The start of the last command.
    used: Instant,
    /// A sign-in that waits holds the session until then (9.3).
    held: Option<Instant>,
}

/// The place of one session, from its first command to its end.
pub(super) struct Slot {
    pub(super) key: SessionKey,
    started: Instant,
    times: Mutex<Times>,
    /// True once it ended; the idle watch and a request that waits see it.
    ended: watch::Sender<bool>,
    /// The process of the session while it lives: `end` kills its group
    /// without waiting for the command that uses it.
    pid: Mutex<Option<u32>>,
    /// The process, while it lives. One command at a time uses it.
    pub(super) live: Arc<tokio::sync::Mutex<Option<Session>>>,
}

impl Slot {
    fn new(key: SessionKey) -> Slot {
        let now = Instant::now();
        Slot {
            key,
            started: now,
            times: Mutex::new(Times { used: now, held: None }),
            ended: watch::Sender::new(false),
            pid: Mutex::new(None),
            live: Arc::new(tokio::sync::Mutex::new(None)),
        }
    }

    /// A command uses the session now.
    pub(super) fn touch(&self) {
        lock(&self.times).used = Instant::now();
    }

    /// A sign-in waits until `until` (none: no sign-in waits): the session
    /// stays until then.
    pub(super) fn hold(&self, until: Option<Instant>) {
        lock(&self.times).held = until;
    }

    /// When the session ends with no command: `idle` after the last one, or
    /// later while a sign-in waits.
    pub(super) fn idle_until(&self, idle: Duration) -> Instant {
        let times = lock(&self.times);
        let until = times.used + idle;
        times.held.map_or(until, |held| held.max(until))
    }

    pub(super) fn is_ended(&self) -> bool {
        *self.ended.borrow()
    }

    /// Resolves when the slot ends.
    pub(super) fn ended(&self) -> watch::Receiver<bool> {
        self.ended.subscribe()
    }

    pub(super) fn set_pid(&self, pid: Option<u32>) {
        *lock(&self.pid) = pid;
    }
}

/// The sessions of a host.
#[derive(Default)]
pub(super) struct Sessions {
    slots: Mutex<Vec<Arc<Slot>>>,
}

impl Sessions {
    /// The slot of `key`, and whether it is new. With a new one above
    /// `INVENTORY_SESSIONS_MAX`, the oldest other slot ends.
    pub(super) fn slot(&self, key: &SessionKey) -> (Arc<Slot>, bool) {
        let (slot, oldest) = {
            let mut slots = lock(&self.slots);
            slots.retain(|slot| !slot.is_ended());
            if let Some(slot) = slots.iter().find(|slot| slot.key == *key) {
                return (slot.clone(), false);
            }
            let slot = Arc::new(Slot::new(key.clone()));
            let oldest = match slots.len() >= INVENTORY_SESSIONS_MAX {
                true => slots
                    .iter()
                    .enumerate()
                    .min_by_key(|(_, slot)| slot.started)
                    .map(|(at, _)| at)
                    .map(|at| slots.remove(at)),
                false => None,
            };
            slots.push(slot.clone());
            (slot, oldest)
        };
        if let Some(oldest) = oldest {
            self.end(&oldest);
        }
        (slot, true)
    }

    /// The live slot of `key`, if there is one.
    pub(super) fn find(&self, key: &SessionKey) -> Option<Arc<Slot>> {
        lock(&self.slots).iter().find(|slot| slot.key == *key && !slot.is_ended()).cloned()
    }

    /// Ends every slot that `which` names.
    pub(super) fn end_where(&self, which: impl Fn(&SessionKey) -> bool) {
        let ending: Vec<Arc<Slot>> = lock(&self.slots).iter().filter(|slot| which(&slot.key)).cloned().collect();
        for slot in ending {
            self.end(&slot);
        }
    }

    /// Ends a slot at once: out of the list, its process group killed, and
    /// a request that waits on it gives up. Never waits for the command
    /// that uses it.
    pub(super) fn end(&self, slot: &Arc<Slot>) {
        slot.ended.send_replace(true);
        lock(&self.slots).retain(|other| !Arc::ptr_eq(other, slot));
        let pid = lock(&slot.pid).take();
        match slot.live.try_lock() {
            Ok(mut live) => {
                if let Some(mut session) = live.take() {
                    tracing::info!(agent = %slot.key.agent, account = %slot.key.account, pid = session.pid(), "an inventory session of Claude ends");
                    session.kill();
                }
            }
            // A command uses it: its group is killed here, and the request
            // that waits gives up (`Session::ask`).
            Err(_) => {
                if let Some(group) = pid.and_then(|pid| rustix::process::Pid::from_raw(pid as i32)) {
                    tracing::info!(agent = %slot.key.agent, account = %slot.key.account, pid = group.as_raw_nonzero().get(), "an inventory session of Claude ends while a command uses it");
                    if let Err(error) = rustix::process::kill_process_group(group, rustix::process::Signal::KILL)
                        && error != rustix::io::Errno::SRCH
                    {
                        tracing::warn!(%error, "the group of an inventory session could not be killed");
                    }
                }
            }
        }
    }

    /// The live slots, oldest first.
    #[cfg(test)]
    pub(super) fn keys(&self) -> Vec<SessionKey> {
        lock(&self.slots).iter().map(|slot| slot.key.clone()).collect()
    }
}

/// A stand-in of Claude for the tests of this card: `python3` with a
/// script in `dir` that answers `initialize`, and `mcp_status` with one
/// `pending` server named after the number of the ask (`s1`, `s2`, …), or
/// never with `mute`.
#[cfg(test)]
pub(super) fn stand_in(dir: &std::path::Path, mute: bool) -> Spec {
    let script = dir.join(if mute { "mute.py" } else { "claude.py" });
    let text = r#"
import json, sys
MUTE = MUTED
asked = 0
for line in sys.stdin:
    message = json.loads(line)
    kind = message.get("request", {}).get("subtype")
    body = None
    if kind == "initialize":
        body = {"claude_code_version": "9.9.9"}
    elif kind == "mcp_status" and not MUTE:
        asked += 1
        body = {"mcpServers": [{"name": "s%d" % asked, "status": "pending"}]}
    if body is not None:
        answer = {"subtype": "success", "request_id": message["request_id"], "response": body}
        print(json.dumps({"type": "control_response", "response": answer}), flush=True)
"#;
    std::fs::write(&script, text.replace("MUTED", if mute { "True" } else { "False" })).expect("the script");
    Spec {
        program: vec!["python3".to_string(), script.to_string_lossy().into_owned()],
        cwd: dir.to_path_buf(),
        ..Spec::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(folder: &str) -> SessionKey {
        SessionKey {
            agent: "claude".to_string(),
            account: "a".to_string(),
            folder: PathBuf::from(folder),
        }
    }

    #[test]
    fn e1202_a_third_session_ends_the_oldest() {
        let sessions = Sessions::default();
        let (first, new) = sessions.slot(&key("/a"));
        assert!(new);
        let (again, new) = sessions.slot(&key("/a"));
        assert!(!new && Arc::ptr_eq(&first, &again));
        let (second, _) = sessions.slot(&key("/b"));
        assert!(!first.is_ended());
        let (_, new) = sessions.slot(&key("/c"));
        assert!(new && first.is_ended() && !second.is_ended());
        assert_eq!(sessions.keys(), [key("/b"), key("/c")]);
        sessions.end_where(|key| key.folder == std::path::Path::new("/c"));
        assert_eq!(sessions.keys(), [key("/b")]);
        assert!(sessions.find(&key("/c")).is_none());
    }

    /// 9.1: the end of a slot (the stop of the engine, an archive) kills its
    /// process at once, while a command holds the session and waits for an
    /// answer; that command gives up then, not after its wait.
    #[tokio::test]
    async fn e1202_the_end_of_a_slot_stops_the_command_that_waits() {
        let dir = tempfile::tempdir().expect("temp dir");
        let sessions = Sessions::default();
        let (slot, _) = sessions.slot(&key("/a"));
        let session = Session::start(&stand_in(dir.path(), true), Duration::from_secs(30), &slot)
            .await
            .expect("a session");
        assert_eq!(session.version, "9.9.9");
        let group = rustix::process::Pid::from_raw(session.pid() as i32).expect("a pid");
        *slot.live.lock().await = Some(session);
        let live = slot.live.clone();
        let asked = tokio::spawn(async move {
            let mut live = live.lock_owned().await;
            let session = live.as_mut().expect("the session");
            session.ask(json!({ "subtype": "mcp_status" }), Duration::from_secs(60)).await
        });
        while slot.live.try_lock().is_ok() {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        let started = Instant::now();
        sessions.end(&slot);
        let answer = tokio::time::timeout(Duration::from_secs(10), asked)
            .await
            .expect("the command gives up at once")
            .expect("the task");
        assert_eq!(answer.err().as_deref(), Some("the inventory session ended"));
        while rustix::process::test_kill_process_group(group).is_ok() {
            assert!(started.elapsed() < Duration::from_secs(10), "the process still runs");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert!(slot.is_ended() && sessions.find(&key("/a")).is_none());
        // A slot that ended starts nothing: a new session there gives up at once.
        let again = Session::start(&stand_in(dir.path(), false), Duration::from_secs(30), &slot).await;
        assert_eq!(again.err().as_deref(), Some("the inventory session ended"));
    }

    #[test]
    fn e1202_a_sign_in_holds_an_idle_session_until_it_ends() {
        let slot = Slot::new(key("/a"));
        let idle = Duration::from_secs(300);
        let base = slot.idle_until(idle);
        slot.hold(Some(Instant::now() + Duration::from_secs(600)));
        assert!(slot.idle_until(idle) > base + Duration::from_secs(200));
        slot.hold(None);
        assert!(
            slot.idle_until(idle) <= base + Duration::from_secs(1),
            "a finished sign-in holds it no more"
        );
    }
}
