//! Card E1903. "Restart this Mac" (CONTRACTS-8.md 19.5): when idle, the
//! turns that run end first, as `deploy/deploy-host.sh` waits for them;
//! then the engine asks loginwindow to restart, with an Apple event that a
//! process of the owner may send with no password. loginwindow asks each app
//! to quit; an app with a document that is not saved can stop it, and then
//! the engine is still here after `RESTART_STALL`, and says so.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use pitwall_core::EngineError;
use pitwall_core::limits::{MACHINE_TURN_STEP, MACHINE_TURN_WAIT, RESTART_SEND_TIMEOUT, RESTART_STALL};
use pitwall_protocol::pb;

use super::runner::MachineRunner;
use crate::engine::now_ms;

pub(crate) const OSASCRIPT: &str = "/usr/bin/osascript";

/// kAERestart (`aevt`/`rest`) to loginwindow: it quits the apps, then
/// restarts. No administrator password and no consent prompt: loginwindow
/// takes Apple events of the session's own processes. `System Events` would
/// need the owner's consent first ("… wants to control System Events"), and
/// `shutdown -r` needs an administrator.
pub(crate) const RESTART_SCRIPT: &str = "tell application \"loginwindow\" to «event aevtrest»";

/// The waits of a restart: `MACHINE_TURN_WAIT`, `MACHINE_TURN_STEP` and
/// `RESTART_STALL`. A test makes them short.
#[derive(Debug, Clone, Copy)]
pub(crate) struct RestartWaits {
    pub turn_wait: Duration,
    pub turn_step: Duration,
    pub stall: Duration,
}

impl Default for RestartWaits {
    fn default() -> RestartWaits {
        RestartWaits {
            turn_wait: MACHINE_TURN_WAIT,
            turn_step: MACHINE_TURN_STEP,
            stall: RESTART_STALL,
        }
    }
}

/// The restart of the engine's machine, and which ask it is.
#[derive(Debug, Default)]
pub(crate) struct Restart {
    /// As `machine_restart` shows it.
    shown: pb::MachineRestart,
    /// One more at each `begin` of a new restart: the `run` of an older ask,
    /// which a cancel stopped, never carries a newer one.
    generation: u64,
    /// Its `run` asks macOS now: too late to cancel it, or to begin another.
    sending: bool,
}

pub(crate) type RestartSlot = Arc<Mutex<Restart>>;

fn with<T>(slot: &RestartSlot, edit: impl FnOnce(&mut Restart) -> T) -> T {
    match slot.lock() {
        Ok(mut restart) => edit(&mut restart),
        Err(poisoned) => edit(&mut poisoned.into_inner()),
    }
}

pub(crate) fn state_of(slot: &RestartSlot) -> pb::MachineRestart {
    with(slot, |restart| restart.shown.clone())
}

fn change(slot: &RestartSlot, edit: impl FnOnce(&mut pb::MachineRestart)) {
    with(slot, |restart| edit(&mut restart.shown))
}

/// Marks a new restart as waiting, unless one waits or was sent: that one
/// stays, and an ask for "now" makes a waiting one go now. `Some` with the
/// number of a new one, for `run` to carry.
pub(crate) fn begin(slot: &RestartSlot, now: bool) -> Option<u64> {
    with(slot, |restart| match restart.shown.state() {
        pb::RestartState::Waiting => {
            restart.shown.now |= now;
            None
        }
        pb::RestartState::Sent => None,
        _ => {
            restart.generation += 1;
            restart.sending = false;
            restart.shown = pb::MachineRestart {
                state: pb::RestartState::Waiting as i32,
                asked_ms: now_ms(),
                now,
                ..Default::default()
            };
            Some(restart.generation)
        }
    })
}

/// Stops a restart that waits. One that macOS is asked for now, or was
/// sent, stays as it is.
pub(crate) fn cancel(slot: &RestartSlot) {
    with(slot, |restart| {
        if restart.shown.state() == pb::RestartState::Waiting && !restart.sending {
            restart.shown.state = pb::RestartState::Cancelled as i32;
            restart.shown.turns = 0;
        }
    });
}

/// Carries the restart that `begin` numbered `generation`: waits for the
/// turns that run (`turns` counts them; a count that fails is a turn that
/// runs) unless it is "now", for at most `turn_wait`, then asks macOS. Ends
/// early when it is cancelled, or when a newer ask took its place.
pub(crate) async fn run(
    slot: RestartSlot,
    generation: u64,
    runner: Arc<dyn MachineRunner>,
    turns: impl Fn() -> Result<usize, EngineError> + Send,
    waits: RestartWaits,
) {
    let started = tokio::time::Instant::now();
    loop {
        // Counted outside the lock of the slot: `turns` reads the store.
        let running = match turns() {
            Ok(running) => Some(running),
            Err(error) => {
                tracing::warn!(%error, "the turns that run were not counted: the restart of this Mac waits as for one");
                None
            }
        };
        let waited = started.elapsed() >= waits.turn_wait;
        // The look, the choice to go and its mark are one step: a cancel
        // after it is too late, and a cancel before it stops this run.
        let free = with(&slot, |restart| {
            if restart.generation != generation || restart.shown.state() != pb::RestartState::Waiting {
                return None;
            }
            if let Some(running) = running {
                restart.shown.turns = u32::try_from(running).unwrap_or(u32::MAX);
            }
            let free = restart.shown.now || running == Some(0);
            restart.sending = free || waited;
            Some(free)
        });
        match free {
            None => {
                tracing::info!("the restart of this Mac was stopped while it waited");
                return;
            }
            Some(true) => break,
            Some(false) if waited => {
                tracing::warn!(
                    turns = ?running,
                    "the restart of this Mac waited for turns as long as it may: it goes on"
                );
                break;
            }
            Some(false) => tokio::time::sleep(waits.turn_step).await,
        }
    }
    let args = ["-e".to_string(), RESTART_SCRIPT.to_string()];
    let failed = match runner.run_for(OSASCRIPT, &args, RESTART_SEND_TIMEOUT).await {
        Ok(ran) if ran.ok() => None,
        Ok(ran) => {
            let said = ran
                .stderr
                .lines()
                .map(str::trim)
                .rfind(|line| !line.is_empty())
                .unwrap_or("no text")
                .to_string();
            Some(format!("macOS did not take the restart: {said}"))
        }
        Err(error) => Some(format!("macOS was not asked to restart: {}", error.message)),
    };
    if let Some(text) = failed {
        tracing::error!(%text, "the restart of this Mac failed");
        change(&slot, |restart| {
            restart.state = pb::RestartState::Failed as i32;
            restart.text = text;
        });
        return;
    }
    tracing::warn!("this Mac restarts: loginwindow was asked");
    change(&slot, |restart| {
        restart.state = pb::RestartState::Sent as i32;
        restart.sent_ms = now_ms();
        restart.turns = 0;
    });
    // The engine stops with the Mac. Still here: an app stopped the restart.
    tokio::time::sleep(waits.stall).await;
    change(&slot, |restart| {
        if restart.state() == pb::RestartState::Sent {
            tracing::error!("this Mac did not restart");
            restart.state = pb::RestartState::Failed as i32;
            restart.text = "This Mac did not restart. An app may have stopped it, for example one with a document that is not saved: look at its screen, or try again.".to_string();
        }
    });
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicUsize, Ordering};

    use super::super::runner::fake::FakeRunner;
    use super::*;

    fn short() -> RestartWaits {
        RestartWaits {
            turn_wait: Duration::from_millis(400),
            turn_step: Duration::from_millis(20),
            stall: Duration::from_millis(50),
        }
    }

    fn mac(osascript: i32) -> Arc<FakeRunner> {
        let runner = FakeRunner::mac();
        runner.said(
            OSASCRIPT,
            osascript,
            "",
            if osascript == 0 {
                ""
            } else {
                "execution error: not allowed (-1743)\n"
            },
        );
        Arc::new(runner)
    }

    /// Up to 15 s, for a loaded test run; it ends as soon as the state is there.
    async fn wait_for(slot: &RestartSlot, state: pb::RestartState) {
        for _ in 0..3_000 {
            if state_of(slot).state() == state {
                return;
            }
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        panic!("the restart never reached {state:?}: {:?}", state_of(slot));
    }

    #[tokio::test]
    async fn e1903_when_idle_waits_for_the_turns_then_asks_loginwindow() {
        let slot: RestartSlot = Default::default();
        let runner = mac(0);
        let generation = begin(&slot, false).expect("a new restart");
        assert_eq!(begin(&slot, false), None, "a second ask joins the first");
        let turns = Arc::new(AtomicUsize::new(2));
        let counted = turns.clone();
        let task = tokio::spawn(run(
            slot.clone(),
            generation,
            runner.clone(),
            move || Ok(counted.load(Ordering::SeqCst)),
            short(),
        ));
        // The task counted the turns at least once.
        for _ in 0..3_000 {
            if state_of(&slot).turns == 2 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        let waiting = state_of(&slot);
        assert_eq!((waiting.state(), waiting.turns), (pb::RestartState::Waiting, 2));
        assert!(runner.log().is_empty(), "nothing is asked of macOS while turns run");
        turns.store(0, Ordering::SeqCst);
        wait_for(&slot, pb::RestartState::Sent).await;
        assert_eq!(runner.log(), [format!("osascript -e {RESTART_SCRIPT}")]);
        assert!(state_of(&slot).sent_ms > 0);
        // Still here after the stall: an app stopped it.
        task.await.expect("the task");
        let failed = state_of(&slot);
        assert_eq!(failed.state(), pb::RestartState::Failed);
        assert!(failed.text.starts_with("This Mac did not restart."), "{}", failed.text);
    }

    #[tokio::test]
    async fn e1903_when_idle_goes_on_after_the_turn_wait_and_now_does_not_wait() {
        let slot: RestartSlot = Default::default();
        let runner = mac(0);
        let generation = begin(&slot, false).expect("a new restart");
        let started = std::time::Instant::now();
        let task = tokio::spawn(run(slot.clone(), generation, runner.clone(), || Ok(1), short()));
        wait_for(&slot, pb::RestartState::Sent).await;
        assert!(started.elapsed() >= short().turn_wait, "it waited the whole wait");
        task.await.expect("the task");
        // "Now", with a turn that runs: asked at once, never after the turn wait (here a minute).
        let now: RestartSlot = Default::default();
        let generation = begin(&now, true).expect("a new restart");
        let started = std::time::Instant::now();
        let long = RestartWaits {
            turn_wait: Duration::from_secs(60),
            ..short()
        };
        let task = tokio::spawn(run(now.clone(), generation, runner.clone(), || Ok(3), long));
        wait_for(&now, pb::RestartState::Sent).await;
        assert!(started.elapsed() < long.turn_wait);
        task.await.expect("the task");
    }

    #[tokio::test]
    async fn e1903_a_waiting_restart_is_cancelled_or_made_now() {
        let slot: RestartSlot = Default::default();
        let runner = mac(0);
        let generation = begin(&slot, false).expect("a new restart");
        let task = tokio::spawn(run(slot.clone(), generation, runner.clone(), || Ok(1), short()));
        tokio::time::sleep(Duration::from_millis(40)).await;
        cancel(&slot);
        task.await.expect("the task");
        assert_eq!(state_of(&slot).state(), pb::RestartState::Cancelled);
        assert!(runner.log().is_empty(), "a cancelled restart asks nothing");
        // A new ask after the cancel starts again; "now" makes it go.
        let generation = begin(&slot, false).expect("a new restart");
        let task = tokio::spawn(run(slot.clone(), generation, runner.clone(), || Ok(1), short()));
        tokio::time::sleep(Duration::from_millis(40)).await;
        assert_eq!(begin(&slot, true), None);
        wait_for(&slot, pb::RestartState::Sent).await;
        task.abort();
        // A sent restart cannot be cancelled.
        cancel(&slot);
        assert_eq!(state_of(&slot).state(), pb::RestartState::Sent);
    }

    #[tokio::test]
    async fn e1903_a_refused_apple_event_fails_with_its_words() {
        let slot: RestartSlot = Default::default();
        let generation = begin(&slot, true).expect("a new restart");
        run(slot.clone(), generation, mac(1), || Ok(0), short()).await;
        let failed = state_of(&slot);
        assert_eq!(failed.state(), pb::RestartState::Failed);
        assert_eq!(failed.text, "macOS did not take the restart: execution error: not allowed (-1743)");
    }

    /// Review fix: a cancel then a new ask within a step of the turn wait.
    /// The run of the cancelled ask ends when it wakes, and never asks
    /// macOS: only the run of the new ask does, once.
    #[tokio::test]
    async fn e1903_a_cancelled_run_never_carries_the_ask_after_it() {
        let slot: RestartSlot = Default::default();
        let runner = mac(0);
        let first = begin(&slot, false).expect("a new restart");
        let old = tokio::spawn(run(slot.clone(), first, runner.clone(), || Ok(1), short()));
        tokio::time::sleep(Duration::from_millis(40)).await;
        cancel(&slot);
        let second = begin(&slot, false).expect("a new restart after the cancel");
        assert_ne!(first, second);
        assert_eq!(state_of(&slot).state(), pb::RestartState::Waiting);
        // The old run wakes to a restart that waits, of the new ask: it ends.
        tokio::time::timeout(Duration::from_secs(15), old)
            .await
            .expect("the run of the cancelled ask ended")
            .expect("the task");
        assert_eq!(state_of(&slot).state(), pb::RestartState::Waiting);
        assert!(runner.log().is_empty(), "the old run asked macOS");
        // The run of the new ask carries it, alone.
        let task = tokio::spawn(run(slot.clone(), second, runner.clone(), || Ok(0), short()));
        wait_for(&slot, pb::RestartState::Sent).await;
        task.abort();
        assert_eq!(runner.log(), [format!("osascript -e {RESTART_SCRIPT}")]);
    }

    /// Review fix: "when idle" with turns that cannot be counted waits as
    /// for a turn that runs, then goes on after the turn wait; a count that
    /// works again lets it go at once.
    #[tokio::test]
    async fn e1903_turns_that_cannot_be_counted_are_a_turn_that_runs() {
        let not_read = || -> Result<usize, EngineError> { Err(EngineError::internal("reading the workspaces", "the store is locked")) };
        let slot: RestartSlot = Default::default();
        let runner = mac(0);
        let generation = begin(&slot, false).expect("a new restart");
        let started = std::time::Instant::now();
        let task = tokio::spawn(run(slot.clone(), generation, runner.clone(), not_read, short()));
        tokio::time::sleep(Duration::from_millis(100)).await;
        if started.elapsed() < short().turn_wait {
            assert_eq!(state_of(&slot).state(), pb::RestartState::Waiting);
            assert!(runner.log().is_empty(), "nothing is asked of macOS while the turns are not known");
        }
        wait_for(&slot, pb::RestartState::Sent).await;
        assert!(started.elapsed() >= short().turn_wait, "it waited the whole wait");
        task.abort();

        let slot: RestartSlot = Default::default();
        let generation = begin(&slot, false).expect("a new restart");
        let counted = Arc::new(AtomicUsize::new(0));
        let failing = counted.clone();
        let long = RestartWaits {
            turn_wait: Duration::from_secs(60),
            ..short()
        };
        let task = tokio::spawn(run(
            slot.clone(),
            generation,
            runner.clone(),
            move || {
                if failing.fetch_add(1, Ordering::SeqCst) < 3 {
                    not_read()
                } else {
                    Ok(0)
                }
            },
            long,
        ));
        wait_for(&slot, pb::RestartState::Sent).await;
        task.abort();
        assert!(counted.load(Ordering::SeqCst) >= 4, "it went before the count worked");
    }
}
