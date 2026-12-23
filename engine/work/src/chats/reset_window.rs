//! The host enforces the organization's longest wait before adding grace or spacing.

use std::collections::HashSet;
use std::time::Duration;

use bastion_agent::decode::AgentKind;
use bastion_core::{
    EngineError,
    limits::{LIMIT_RESET_DAY_WAIT, LIMIT_RESET_SHORT_WAIT},
};
use bastion_protocol::{
    ids::{is_valid_id, new_id},
    pb::{self, ReadResetWindow, ResetWindow, SetResetWindow},
};
use bastion_store::{LimitSampleRow, Result as StoreResult, Store, StoreError};

use super::{AtReset, Chat, Engine, EventBody, State, accounts, now_ms};

fn key(id: &str, created: u64) -> String {
    format!("reset_window:{id}:{created}")
}

fn duration(window: &str) -> StoreResult<Option<Duration>> {
    match window {
        "5h" => Ok(Some(LIMIT_RESET_SHORT_WAIT)),
        "24h" => Ok(Some(LIMIT_RESET_DAY_WAIT)),
        "any" => Ok(None),
        _ => Err(StoreError::Invalid("choose 5 hours, 24 hours or any wait".into())),
    }
}

fn saved(store: &Store, org: &pb::Organization) -> StoreResult<(String, String)> {
    let Some(value) = store.engine_value(&key(&org.organization_id, org.created_ms))? else {
        return Ok(("any".into(), String::new()));
    };
    match value.split_once(':') {
        Some((window, revision)) if duration(window).is_ok() && is_valid_id(revision) => Ok((window.into(), revision.into())),
        _ => Err(StoreError::Corrupt("invalid saved automatic restart window".into())),
    }
}

fn reviewed(store: &Store, target: &ReadResetWindow) -> StoreResult<(String, String)> {
    if !is_valid_id(&target.organization_id)
        || target.organization_name.trim().is_empty()
        || target.created_ms == 0
        || i64::try_from(target.created_ms).is_err()
        || !matches!(target.expected_continue_at_reset.as_str(), "" | "on" | "off")
    {
        return Err(StoreError::Invalid("choose an organization and its current restart default".into()));
    }
    let org = store
        .organization(&target.organization_id)?
        .ok_or_else(|| StoreError::NotFound("the organization is gone".into()))?;
    if org.name != target.organization_name
        || org.created_ms != target.created_ms
        || org.continue_at_reset != target.expected_continue_at_reset
    {
        return Err(StoreError::Refused("review the organization and its restart default again".into()));
    }
    saved(store, &org)
}

impl Engine {
    pub(crate) fn read_reset_window(&self, target: ReadResetWindow) -> Result<ResetWindow, EngineError> {
        let (window, revision) = self.store(|store| reviewed(store, &target))?;
        Ok(ResetWindow {
            target: Some(target),
            window,
            revision,
        })
    }

    pub(crate) fn set_reset_window(&self, request: SetResetWindow) -> Result<(), EngineError> {
        let target = request.target.ok_or_else(|| EngineError::invalid("choose an organization"))?;
        let _ = duration(&request.window)?;
        if !request.expected_revision.is_empty() && !is_valid_id(&request.expected_revision) {
            return Err(EngineError::invalid("review the restart window again"));
        }
        let workspaces = self.store(|store| {
            let (_, revision) = reviewed(store, &target)?;
            if target.expected_continue_at_reset == "off" || revision != request.expected_revision {
                return Err(StoreError::Refused(
                    "review the restart window and automatic restart default again".into(),
                ));
            }
            let projects: HashSet<_> = store
                .projects()?
                .into_iter()
                .filter(|p| p.organization_id == target.organization_id)
                .map(|p| p.project_id)
                .collect();
            let workspaces: HashSet<_> = store
                .workspaces()?
                .into_iter()
                .filter(|w| projects.contains(&w.project_id))
                .map(|w| w.workspace_id)
                .collect();
            store.set_engine_value(
                &key(&target.organization_id, target.created_ms),
                &format!("{}:{}", request.window, new_id()),
            )?;
            Ok(workspaces)
        })?;
        // Take chat locks only after releasing the store. A second write can win
        // before this visit, so each wait must use the live policy.
        for chat in self.all_chats().into_iter().filter(|chat| workspaces.contains(&chat.workspace_id)) {
            let mut st = chat.state.blocking_lock();
            if self.chats_stopping() || chat.stops.load(std::sync::atomic::Ordering::SeqCst) != st.stops_seen || !st.reviewable_wait() {
                continue;
            }
            let next = self.store(|store| {
                let policy = Policy::read(store, &chat.workspace_id)?;
                if policy.org.organization_id != target.organization_id || policy.org.created_ms != target.created_ms || !policy.ready {
                    return Ok(None);
                }
                policy.schedule(self, &st, false).map(Some)
            });
            match next {
                Ok(None) => continue,
                Ok(Some(plan)) => self.install_reset(&chat, &mut st, plan),
                Err(error) => {
                    tracing::error!(%error, "could not verify a changed restart window");
                    st.cancel_reset();
                }
            }
            self.publish_chat(&mut st);
        }
        Ok(())
    }
}

/// The journal includes repeated limit notes after account moves and failed starts.
/// Only a new turn can give a later wait a new clock.
pub(super) fn observe(since: &mut Option<u64>, event: &pb::AgentEvent) {
    match &event.body {
        Some(EventBody::TurnStarted(_)) => *since = None,
        Some(EventBody::SessionState(state)) if state.state() == pb::SessionState::LimitWait && since.is_none() => {
            *since = Some(event.ts_ms)
        }
        _ => {}
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum Plan {
    Off,
    Held,
    At(u64),
}

fn measure(since: Option<u64>, reset: u64, window: Option<Duration>) -> StoreResult<Plan> {
    if let Some(limit) = window {
        let elapsed = since
            .filter(|time| *time != 0)
            .and_then(|time| reset.checked_sub(time))
            .ok_or_else(|| StoreError::Refused("the start of this wait could not be verified".into()))?;
        if Duration::from_millis(elapsed) > limit {
            return Ok(Plan::Held);
        }
    }
    Ok(Plan::At(reset))
}

/// Every full window of the same account has to reset. If none is ahead,
/// retain the deadline in the journal, including after a restart.
fn selected(choices: &[(String, Vec<LimitSampleRow>)], recorded: Option<u64>, now: u64) -> Option<u64> {
    choices
        .iter()
        .map(|(_, fresh)| accounts::ready_at(fresh))
        .filter(|at| *at > now)
        .min()
        .or_else(|| recorded.filter(|at| *at != 0 && *at <= now))
}

struct Policy {
    org: pb::Organization,
    window: Option<Duration>,
    ready: bool,
    samples: Vec<LimitSampleRow>,
}

impl Policy {
    fn read(store: &Store, workspace: &str) -> StoreResult<Self> {
        let workspace = store
            .workspace(workspace)?
            .ok_or_else(|| StoreError::NotFound("the workspace is gone".into()))?;
        let project = store
            .project(&workspace.project_id)?
            .ok_or_else(|| StoreError::NotFound("the project is gone".into()))?;
        let org = store
            .organization(&project.organization_id)?
            .ok_or_else(|| StoreError::NotFound("the organization is gone".into()))?;
        let window = duration(&saved(store, &org)?.0)?;
        let ready = workspace.state() == pb::WorkspaceState::Ready;
        Ok(Self {
            org,
            window,
            ready,
            samples: store.latest_limits()?,
        })
    }

    fn enabled(&self, choice: &str) -> StoreResult<bool> {
        match if choice.is_empty() {
            self.org.continue_at_reset.as_str()
        } else {
            choice
        } {
            "" | "on" => Ok(true),
            "off" => Ok(false),
            _ => Err(StoreError::Corrupt("unknown automatic restart choice".into())),
        }
    }

    fn candidates(
        &self,
        kind: AgentKind,
        current: &str,
        owner_account: bool,
        now: u64,
    ) -> impl Iterator<Item = (String, Vec<LimitSampleRow>)> {
        let mut accounts = if !owner_account && self.org.account_change != "manual" {
            accounts::kind_accounts(&self.org, kind.name())
        } else {
            Vec::new()
        };
        if !accounts.iter().any(|a| a == current) {
            accounts.push(current.to_owned());
        }
        accounts.into_iter().map(move |account| {
            let mine = self.samples.iter().filter(|sample| sample.account == account).cloned().collect();
            let fresh = accounts::kind_samples(mine, kind.name(), &account, now);
            (account, fresh)
        })
    }

    fn schedule(&self, engine: &Engine, st: &State, force_on: bool) -> StoreResult<Plan> {
        if !self.ready || (!force_on && !self.enabled(&st.continue_choice)?) {
            return Ok(Plan::Off);
        }
        let kind = st.decoder.kind();
        let now = now_ms();
        let choices: Vec<_> = self.candidates(kind, &st.row.account, st.owner_account, now).collect();
        let reset = selected(&choices, st.limit_wait(), now);
        // With neither, a failed start may have left room on an untried account.
        let room = || {
            choices
                .iter()
                .any(|(name, fresh)| !st.limited.contains(name) && accounts::qualifies(fresh) && engine.has_account_folder(kind, name))
                .then_some(now)
        };
        match reset.or_else(room) {
            Some(reset) => measure(st.wait_since, reset, self.window),
            None => Ok(Plan::Off),
        }
    }
}

impl State {
    pub(super) fn cancel_reset(&mut self) {
        self.wait_no += 1;
        self.continues_at = 0;
        self.reset_plan = Plan::Off;
    }

    fn reviewable_wait(&self) -> bool {
        self.session == pb::SessionState::LimitWait
            && self.limit_wait().is_some()
            && self.reset_plan != Plan::Off
            && self.at_reset == AtReset::No
            && self.continue_choice != "off"
            && self.turn.is_none()
            && self.again.is_none()
            && !self.again_accepted()
            && self.starting.is_none()
            && self.start_prompt.is_none()
            && !self.want_start
            && !self.codex.restart
            && !self.loading
            && self.pending.is_empty()
            && self.next_account.is_none()
            && !self.steer_holds()
            && self
                .run
                .as_ref()
                .is_none_or(|run| run.ready && run.reason.is_none() && self.process.is_some())
    }
}

pub(super) enum Delivery {
    Cancel,
    Held,
    StillFull,
    Resume(String),
}

impl Engine {
    fn install_reset(&self, chat: &Chat, st: &mut State, plan: Plan) {
        st.cancel_reset();
        st.reset_plan = plan;
        if let Plan::At(reset) = plan {
            let grace = u64::try_from(self.agent_waits().reset_grace.as_millis()).unwrap_or(u64::MAX);
            st.continues_at = reset.saturating_add(grace).max(now_ms());
            let (engine, chat_id, wait_no) = (self.clone(), chat.chat_id.clone(), st.wait_no);
            tokio::spawn(async move { engine.continue_at_reset(chat_id, wait_no).await });
        }
    }

    pub(super) fn schedule_reset(&self, chat: &Chat, st: &mut State) {
        let result = tokio::task::block_in_place(|| self.store(|store| Policy::read(store, &chat.workspace_id)?.schedule(self, st, false)));
        match result {
            Ok(plan) => self.install_reset(chat, st, plan),
            Err(error) => {
                tracing::error!(%error, "could not verify a restart window");
                st.cancel_reset();
            }
        }
    }

    pub(super) fn set_reset_choice(&self, chat: &Chat, st: &mut State, on: bool) -> Result<(), EngineError> {
        let value = if on { "on" } else { "off" };
        let busy = st.turn.is_some() || st.again.is_some() || st.again_accepted();
        let plan = tokio::task::block_in_place(|| {
            self.store(|store| {
                let plan = if on && st.limit_wait().is_some() && !busy {
                    Policy::read(store, &chat.workspace_id)?.schedule(self, st, true)?
                } else {
                    Plan::Off
                };
                if plan == Plan::Held {
                    return Err(StoreError::Refused("the reset is too far away for automatic restart".into()));
                }
                store.set_chat_continue_at_reset(&chat.chat_id, value)?;
                Ok(plan)
            })
        })?;
        st.continue_choice = value.into();
        if on {
            st.at_reset = AtReset::No;
        }
        self.install_reset(chat, st, plan);
        Ok(())
    }

    /// Hold the chat lock while checking the current owner, window and account list.
    /// Recheck the original deadline, without charging grace or time asleep.
    pub(super) async fn reset_delivery(&self, chat: &Chat, st: &mut State) -> Result<Delivery, EngineError> {
        let Plan::At(reset) = st.reset_plan else {
            return Ok(Delivery::Cancel);
        };
        let workspace = chat.workspace_id.clone();
        let account = st.row.account.clone();
        let choice = st.continue_choice.clone();
        let owner_account = st.owner_account;
        let kind = st.decoder.kind();
        let since = st.wait_since;
        self.store_blocking(move |engine| {
            let policy = engine.store(|store| Policy::read(store, &workspace))?;
            if !policy.ready || !policy.enabled(&choice)? {
                return Ok(Delivery::Cancel);
            }
            if measure(since, reset, policy.window)? == Plan::Held {
                return Ok(Delivery::Held);
            }
            let available = policy
                .candidates(kind, &account, owner_account, now_ms())
                .find(|(name, samples)| accounts::qualifies(samples) && engine.has_account_folder(kind, name));
            Ok(match available {
                Some((account, _)) => Delivery::Resume(account),
                None => Delivery::StillFull,
            })
        })
        .await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chats::world::codex_world::CodexWorld;
    use bastion_core::limits::LIMIT_RESET_GRACE;

    #[test]
    fn e4592_invalid_saved_policy_does_not_fall_back_to_unlimited() -> StoreResult<()> {
        let store = Store::open_in_memory(now_ms())?;
        let mut org = store.first_organization()?;
        let id = key(&org.organization_id, org.created_ms);
        for malformed in [
            "".to_owned(),
            "5h:".to_owned(),
            "24h:invalid".to_owned(),
            format!("tomorrow:{}", new_id()),
        ] {
            store.set_engine_value(&id, &malformed)?;
            assert!(matches!(saved(&store, &org), Err(StoreError::Corrupt(_))));
        }
        store.set_engine_value(&id, &format!("5h:{}", new_id()))?;
        assert_eq!(saved(&store, &org)?.0, "5h");
        org.created_ms += 1;
        assert_eq!(saved(&store, &org)?, ("any".into(), String::new()));
        Ok(())
    }

    #[test]
    fn e4592_only_the_original_measured_wait_counts_before_grace() -> StoreResult<()> {
        let mut since = None;
        let wait = |ts_ms| pb::AgentEvent {
            ts_ms,
            body: Some(EventBody::SessionState(pb::SessionStateChanged {
                state: pb::SessionState::LimitWait as i32,
            })),
            ..Default::default()
        };
        let start = now_ms();
        observe(&mut since, &wait(start));
        observe(&mut since, &wait(start + 1));
        assert_eq!(since, Some(start));
        for window in [LIMIT_RESET_SHORT_WAIT, LIMIT_RESET_DAY_WAIT] {
            let end = start + window.as_millis() as u64;
            assert_eq!(measure(since, end, Some(window))?, Plan::At(end));
            assert_eq!(measure(since, end + 1, Some(window))?, Plan::Held);
            assert!(measure(since, start - 1, Some(window)).is_err());
        }
        observe(
            &mut since,
            &pb::AgentEvent {
                body: Some(EventBody::TurnStarted(pb::TurnStarted::default())),
                ..Default::default()
            },
        );
        assert_eq!(since, None);
        assert!(measure(since, start, Some(LIMIT_RESET_DAY_WAIT)).is_err());
        assert_eq!(measure(since, start, None)?, Plan::At(start));
        observe(&mut since, &wait(0));
        observe(&mut since, &wait(start));
        assert!(measure(since, start, Some(LIMIT_RESET_DAY_WAIT)).is_err());
        Ok(())
    }

    #[test]
    fn e4592_earliest_eligible_account_uses_its_last_full_window_and_keeps_a_passed_reset() -> StoreResult<()> {
        let start = now_ms();
        let near = start + LIMIT_RESET_SHORT_WAIT.as_millis() as u64;
        let far = start + LIMIT_RESET_DAY_WAIT.as_millis() as u64;
        let full = |name: &str, window: &str, at| LimitSampleRow {
            ts_ms: start,
            account: name.into(),
            agent: "claude".into(),
            window: window.into(),
            used_percent: None,
            resets_at_ms: Some(at),
            status: "rejected".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: None,
            turn_id: None,
        };
        let mut policy = Policy {
            org: pb::Organization {
                accounts: ["a", "b"]
                    .into_iter()
                    .map(|name| pb::AgentAccount {
                        name: name.into(),
                        account_id: new_id(),
                        agent: "claude".into(),
                    })
                    .collect(),
                ..Default::default()
            },
            samples: vec![
                full("a", "five_hour", near - 1),
                full("a", "seven_day", far),
                full("b", "five_hour", near),
            ],
            ready: true,
            window: Some(LIMIT_RESET_SHORT_WAIT),
        };
        let pick = |policy: &Policy, own, now| {
            let choices: Vec<_> = policy.candidates(AgentKind::Claude, "a", own, now).collect();
            selected(&choices, Some(far), now)
        };
        assert_eq!(pick(&policy, false, start), Some(near));
        assert_eq!(pick(&policy, true, start), Some(far));
        policy.org.account_change = "manual".into();
        assert_eq!(pick(&policy, false, start), Some(far));
        let recovered = pick(&policy, false, far + 1).ok_or_else(|| StoreError::Refused("lost the passed reset".into()))?;
        assert_eq!(recovered, far);
        assert_eq!(measure(Some(start), recovered, policy.window)?, Plan::Held);
        assert_eq!(measure(Some(start), recovered, Some(LIMIT_RESET_DAY_WAIT))?, Plan::At(far));
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4592_delivery_checks_the_live_policy_and_later_edits_cannot_revive_a_stopped_chat() -> Result<(), EngineError> {
        let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        let reset = now_ms() / 1_000 + LIMIT_RESET_DAY_WAIT.as_secs();
        tokio::task::block_in_place(|| {
            c.set("mode", "limit-reset");
            c.set("limit", "");
            c.set("resets-at", &reset.to_string());
        });
        let id = c.chat().await.chat_id;
        c.send(&id, "one").await;
        c.wait_listed(&id, "the original timer", |chat| {
            chat.continues_at_ms == reset * 1_000 + LIMIT_RESET_GRACE.as_millis() as u64
        })
        .await;
        let engine = &c.w.engine;
        let chat = engine.chat(&id)?;
        let timer = {
            let mut st = chat.state.lock().await;
            st.continues_at = now_ms();
            st.wait_no
        };
        // A competing write commits before the timer can take its final lock.
        let request = engine
            .store_blocking(|engine| {
                engine.store(|store| {
                    let org = store.first_organization()?;
                    let revision = new_id();
                    store.set_engine_value(&key(&org.organization_id, org.created_ms), &format!("5h:{revision}"))?;
                    Ok(SetResetWindow {
                        target: Some(ReadResetWindow {
                            organization_id: org.organization_id,
                            created_ms: org.created_ms,
                            organization_name: org.name,
                            expected_continue_at_reset: org.continue_at_reset,
                        }),
                        expected_revision: revision,
                        window: "any".into(),
                    })
                })
            })
            .await?;
        engine.clone().continue_at_reset(id.clone(), timer).await;
        assert_eq!(c.listed(&id).reset_too_far, Some(true));
        assert_eq!(c.listed(&id).continues_at_ms, 0);
        c.stop_chat(&id).await;
        engine.store_blocking(move |engine| engine.set_reset_window(request)).await?;
        engine.clone().continue_at_reset(id.clone(), timer).await;
        let stopped = c.listed(&id);
        assert_eq!(stopped.reset_too_far, None);
        assert_eq!(stopped.continues_at_ms, 0);
        assert_eq!(tokio::task::block_in_place(|| c.sent_requests(&id, "turn/start").len()), 1);
        engine.stop_agents().await;
        Ok(())
    }
}
