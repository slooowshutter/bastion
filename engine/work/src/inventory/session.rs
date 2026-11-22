//! The inventory session of Claude (CONTRACTS-12.md 9.1): a Claude process
//! started as a chat starts it, that gets `initialize` and control requests,
//! and never a user message. One for each agent entry, account and folder;
//! at most `INVENTORY_SESSIONS_MAX` on a host (the oldest ends for a new
//! one). Its stderr goes to the log as a chat's does (the driver's).

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use pitwall_agent::claude::driver::{AgentProcess, Output, Spec};
use pitwall_agent::claude::inventory::{Answer, control_request, control_response};
use pitwall_core::limits::INVENTORY_SESSIONS_MAX;
use serde_json::{Value, json};
use tokio::sync::mpsc;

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
    /// `claude_code_version` of the answer to `initialize`.
    pub(super) version: String,
}

impl Session {
    /// Starts Claude with `spec` and sends `initialize`: its answer must come
    /// within `wait`. The error is for the log.
    pub(super) async fn start(spec: &Spec, wait: Duration) -> Result<Session, String> {
        let (process, output) = AgentProcess::start(spec, LABEL).map_err(|error| error.message)?;
        let mut session = Session {
            process,
            output,
            next: 0,
            alive: true,
            version: String::new(),
        };
        match session.ask(json!({ "subtype": "initialize" }), wait).await {
            Ok(Answer::Success(answer)) => {
                session.version = answer["claude_code_version"].as_str().unwrap_or_default().to_string();
                Ok(session)
            }
            Ok(Answer::Error(error)) => {
                session.kill();
                Err(format!("Claude refused initialize: {error}"))
            }
            Err(error) => {
                session.kill();
                Err(error)
            }
        }
    }

    /// One control request, and its answer within `wait`. Every other line
    /// of Claude is read and dropped. The error (the process ended, or no
    /// answer in time) is for the log.
    pub(super) async fn ask(&mut self, request: Value, wait: Duration) -> Result<Answer, String> {
        self.next += 1;
        let id = format!("inventory-{}", self.next);
        if let Err(error) = self.process.write_line(&control_request(&id, request)).await {
            self.alive = false;
            return Err(error.message);
        }
        let deadline = tokio::time::Instant::now() + wait;
        loop {
            match tokio::time::timeout_at(deadline, self.output.recv()).await {
                Err(_) => return Err(format!("Claude did not answer in {} seconds", wait.as_secs())),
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
    ended: AtomicBool,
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
            ended: AtomicBool::new(false),
            live: Arc::new(tokio::sync::Mutex::new(None)),
        }
    }

    /// A command uses the session now.
    pub(super) fn touch(&self) {
        lock(&self.times).used = Instant::now();
    }

    /// A sign-in waits until `until`: the session stays until then.
    pub(super) fn hold(&self, until: Instant) {
        let mut times = lock(&self.times);
        times.held = Some(times.held.map_or(until, |held| held.max(until)));
    }

    /// When the session ends with no command: `idle` after the last one, or
    /// later while a sign-in waits.
    pub(super) fn idle_until(&self, idle: Duration) -> Instant {
        let times = lock(&self.times);
        let until = times.used + idle;
        times.held.map_or(until, |held| held.max(until))
    }

    pub(super) fn is_ended(&self) -> bool {
        self.ended.load(Ordering::SeqCst)
    }
}

/// The sessions of a host.
#[derive(Default)]
pub(super) struct Sessions {
    slots: Mutex<Vec<Arc<Slot>>>,
}

impl Sessions {
    /// The slot of `key`, and whether it is new. With a new one above
    /// `INVENTORY_SESSIONS_MAX`, the oldest other slot is taken out and
    /// given back: the caller ends it.
    pub(super) fn slot(&self, key: &SessionKey) -> (Arc<Slot>, bool, Option<Arc<Slot>>) {
        let mut slots = lock(&self.slots);
        slots.retain(|slot| !slot.is_ended());
        if let Some(slot) = slots.iter().find(|slot| slot.key == *key) {
            return (slot.clone(), false, None);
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
        if let Some(oldest) = &oldest {
            oldest.ended.store(true, Ordering::SeqCst);
        }
        slots.push(slot.clone());
        (slot, true, oldest)
    }

    /// The live slot of `key`, if there is one.
    pub(super) fn find(&self, key: &SessionKey) -> Option<Arc<Slot>> {
        lock(&self.slots).iter().find(|slot| slot.key == *key && !slot.is_ended()).cloned()
    }

    /// Ends a slot: out of the list, and its process killed when the
    /// command that uses it ends.
    pub(super) async fn end(&self, slot: &Arc<Slot>) {
        slot.ended.store(true, Ordering::SeqCst);
        lock(&self.slots).retain(|other| !Arc::ptr_eq(other, slot));
        if let Some(mut session) = slot.live.lock().await.take() {
            tracing::info!(agent = %slot.key.agent, account = %slot.key.account, pid = session.pid(), "an inventory session of Claude ends");
            session.kill();
        }
    }

    /// The live slots, oldest first.
    #[cfg(test)]
    pub(super) fn keys(&self) -> Vec<SessionKey> {
        lock(&self.slots).iter().map(|slot| slot.key.clone()).collect()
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
        let (first, new, gone) = sessions.slot(&key("/a"));
        assert!(new && gone.is_none());
        let (again, new, _) = sessions.slot(&key("/a"));
        assert!(!new && Arc::ptr_eq(&first, &again));
        let (_, _, gone) = sessions.slot(&key("/b"));
        assert!(gone.is_none());
        let (_, new, gone) = sessions.slot(&key("/c"));
        assert!(new);
        let gone = gone.expect("the oldest goes");
        assert!(Arc::ptr_eq(&gone, &first) && first.is_ended());
        assert_eq!(sessions.keys(), [key("/b"), key("/c")]);
    }

    #[test]
    fn e1202_a_sign_in_holds_an_idle_session() {
        let slot = Slot::new(key("/a"));
        let idle = Duration::from_secs(300);
        let base = slot.idle_until(idle);
        slot.hold(Instant::now() + Duration::from_secs(600));
        assert!(slot.idle_until(idle) > base + Duration::from_secs(200));
        slot.hold(Instant::now());
        assert!(
            slot.idle_until(idle) > base + Duration::from_secs(200),
            "a shorter hold does not shorten it"
        );
    }
}
