//! Real code of P4.0 (CONTRACTS-4.md 21.2, after the second check). The
//! calls of the hub that wait (5.3): an engine question, a call of an
//! outside server, a nested run, a device request. A call is known by its
//! key `(Caller.connection, JSON-RPC id)`.
//!
//! **Every call that waits ends** when one of these comes first: a
//! `notifications/cancelled` of the agent for its key (`cancel`), the end of
//! the turn of the chat or `interrupt_chat` or a stop of its process
//! (`end_chat`, called from `chats.rs` by card E411), the end of the
//! `pitwall mcp` connection (`end_connection`). A cancel for a key that no
//! call holds yet is kept (the last `HUB_CALLS_MAX` keys of each
//! connection): such a call does not run.

use std::collections::{HashMap, VecDeque};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use pitwall_core::limits::HUB_CALLS_MAX;
use serde_json::Value;
use tokio::sync::watch;

/// The key of a call: the connection, and the JSON-RPC `id` as JSON text
/// (so `1` and `"1"` are two keys, as JSON-RPC says).
type Key = (u64, String);

/// One call that waits.
struct Live {
    chat_id: String,
    /// Tells the call that it ended. Dropping it ends the call too.
    end: watch::Sender<bool>,
    /// Which registration this is: a later call with the same key gets a
    /// new number, so the guard of the old one never removes it.
    number: u64,
}

#[derive(Default)]
struct State {
    live: HashMap<Key, Live>,
    /// Cancelled keys that no call held yet, oldest first, for each connection.
    cancelled: HashMap<u64, VecDeque<String>>,
    next: u64,
}

/// The calls that wait, of every connection.
pub(crate) struct HubCalls {
    state: Arc<Mutex<State>>,
}

/// A poisoned lock only means that another thread panicked while it held
/// it; the map is still whole.
fn lock(state: &Mutex<State>) -> MutexGuard<'_, State> {
    state.lock().unwrap_or_else(PoisonError::into_inner)
}

fn key(connection: u64, id: &Value) -> Key {
    (connection, id.to_string())
}

impl HubCalls {
    pub(crate) fn new() -> HubCalls {
        HubCalls {
            state: Arc::new(Mutex::new(State::default())),
        }
    }

    /// Registers the call of `id` on `connection` for `chat_id`. `None`: the
    /// key was cancelled before; the call does not run and gets no reply.
    pub(crate) fn register(&self, connection: u64, id: &Value, chat_id: &str) -> Option<CallGuard> {
        let key = key(connection, id);
        let mut state = lock(&self.state);
        if let Some(kept) = state.cancelled.get_mut(&connection)
            && let Some(at) = kept.iter().position(|old| *old == key.1)
        {
            kept.remove(at);
            return None;
        }
        state.next += 1;
        let number = state.next;
        let (end, ended) = watch::channel(false);
        state.live.insert(
            key.clone(),
            Live {
                chat_id: chat_id.to_string(),
                end,
                number,
            },
        );
        Some(CallGuard {
            state: self.state.clone(),
            key,
            number,
            chat_id: chat_id.to_string(),
            ended,
        })
    }

    /// `notifications/cancelled` for this key: the call ends; a key that no
    /// call holds yet is kept as cancelled.
    pub(crate) fn cancel(&self, connection: u64, id: &Value) {
        let key = key(connection, id);
        let mut state = lock(&self.state);
        if let Some(live) = state.live.remove(&key) {
            let _ = live.end.send(true);
            return;
        }
        let kept = state.cancelled.entry(connection).or_default();
        kept.push_back(key.1);
        while kept.len() > HUB_CALLS_MAX {
            kept.pop_front();
        }
    }

    /// The turn of the chat ended, it was interrupted, or its process
    /// stopped: every call of the chat ends.
    #[allow(dead_code)] // Called from `chats.rs` by card E411.
    pub(crate) fn end_chat(&self, chat_id: &str) {
        let mut state = lock(&self.state);
        state.live.retain(|_, live| {
            let ends = live.chat_id == chat_id;
            if ends {
                let _ = live.end.send(true);
            }
            !ends
        });
    }

    /// The connection ended: every call of it ends, and its kept keys go.
    pub(crate) fn end_connection(&self, connection: u64) {
        let mut state = lock(&self.state);
        state.live.retain(|key, live| {
            let ends = key.0 == connection;
            if ends {
                let _ = live.end.send(true);
            }
            !ends
        });
        state.cancelled.remove(&connection);
    }
}

/// One call that waits. Dropping it removes its key.
pub(crate) struct CallGuard {
    state: Arc<Mutex<State>>,
    key: Key,
    number: u64,
    chat_id: String,
    ended: watch::Receiver<bool>,
}

impl CallGuard {
    /// Returns when the call ends by one of the ways above. Cancel safe: a
    /// `select!` may drop it and call it again.
    #[allow(dead_code)] // Awaited by the cards E410, E411, E414 and E415b.
    pub(crate) async fn ended(&self) {
        let mut ended = self.ended.clone();
        // An error: the sender is gone, which only an end does.
        let _ = ended.wait_for(|ended| *ended).await;
    }

    /// The chat of the call.
    #[allow(dead_code)] // Read by the cards E411, E414 and E415b.
    pub(crate) fn chat_id(&self) -> &str {
        &self.chat_id
    }
}

impl Drop for CallGuard {
    fn drop(&mut self) {
        let mut state = lock(&self.state);
        if state.live.get(&self.key).is_some_and(|live| live.number == self.number) {
            state.live.remove(&self.key);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use serde_json::json;

    use super::*;

    async fn ends(guard: &CallGuard) -> bool {
        tokio::time::timeout(Duration::from_millis(200), guard.ended()).await.is_ok()
    }

    #[tokio::test]
    async fn e411_calls_cancel_before_register_skips_the_call() {
        let calls = HubCalls::new();
        calls.cancel(1, &json!(7));
        assert!(calls.register(1, &json!(7), "c").is_none());
        // The kept key is used once; the number 7 of another connection is another key.
        assert!(calls.register(1, &json!(7), "c").is_some());
        assert!(calls.register(2, &json!("7"), "c").is_some());
    }

    #[tokio::test]
    async fn e411_calls_cancel_chat_and_connection_end_the_guard() {
        let calls = HubCalls::new();
        let first = calls.register(1, &json!(1), "a").expect("a call");
        let second = calls.register(1, &json!(2), "b").expect("a call");
        let third = calls.register(2, &json!(1), "b").expect("a call");
        assert!(!ends(&first).await);
        calls.cancel(1, &json!(1));
        assert!(ends(&first).await);
        calls.end_chat("b");
        assert!(ends(&second).await && ends(&third).await);
        let fourth = calls.register(3, &json!(1), "c").expect("a call");
        calls.end_connection(3);
        assert!(ends(&fourth).await);
        assert_eq!(fourth.chat_id(), "c");
    }

    #[tokio::test]
    async fn e411_calls_keep_the_last_cancelled_keys_only() {
        let calls = HubCalls::new();
        for id in 0..=HUB_CALLS_MAX {
            calls.cancel(1, &json!(id));
        }
        // The oldest went; the others are kept.
        assert!(calls.register(1, &json!(0), "c").is_some());
        assert!(calls.register(1, &json!(HUB_CALLS_MAX), "c").is_none());
    }

    #[tokio::test]
    async fn e411_calls_drop_removes_only_its_own_key() {
        let calls = HubCalls::new();
        let old = calls.register(1, &json!(1), "c").expect("a call");
        let new = calls.register(1, &json!(1), "c").expect("a call with the same key");
        drop(old);
        calls.cancel(1, &json!(1));
        assert!(ends(&new).await, "the drop of the old guard removed the new call");
    }
}
