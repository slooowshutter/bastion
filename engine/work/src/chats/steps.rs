//! Card E1201. The steps of a start of a Claude process (CONTRACTS-12.md
//! sections 2, 3 and 5): their times, the transient `start_steps` events
//! while the start runs, Claude's debug file read live for the names and
//! times of its hooks and servers, and when the start ends the stored note,
//! the row of `chat_start` and the log lines.
//!
//! A start begins when a start of a process of a Claude chat begins
//! (`Engine::begin_start`) and ends at the first output of the agent for
//! that prompt, when it fails, or when it is stopped. The session manager
//! calls in at each moment of 2.2; this file keeps the times.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;

use pitwall_agent::claude::debug_log::{self, DebugLine, Part};
use pitwall_agent::{Source, notes};
use pitwall_core::limits::{
    DEBUG_FILE_POLL, DEBUG_FILE_READ_MAX_BYTES, DEBUG_FILES_KEPT, START_CHILDREN_MAX, START_SLOW_WARN, START_STEPS_EVERY,
};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_store::ChatStartRow;
use serde_json::Value;
use tokio::io::AsyncReadExt;

use super::{Chat, State};
use crate::engine::{Engine, now_ms};

/// The six steps of 2.2, in their order.
pub(super) const STEP_IDS: [&str; 6] = ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"];
pub(super) const PREPARE: usize = 0;
pub(super) const SPAWN: usize = 1;
pub(super) const HOOKS: usize = 2;
pub(super) const CHECKPOINT: usize = 3;
pub(super) const MCP: usize = 4;
pub(super) const FIRST_REPLY: usize = 5;

/// How a start ended: the column `chat_start.outcome`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum Outcome {
    /// The first output of the agent came.
    Ok,
    /// The start failed, or its process crashed.
    Failed,
    /// The owner, an archive, the planned stop of the engine or the engine
    /// itself stopped it (a change of model, tools or account), or its
    /// prompt left before it was given.
    Stopped,
}

impl Outcome {
    fn name(self) -> &'static str {
        match self {
            Outcome::Ok => "ok",
            Outcome::Failed => "failed",
            Outcome::Stopped => "stopped",
        }
    }
}

/// One start that runs.
pub(super) struct Start {
    pub(super) start_id: String,
    started_ms: u64,
    started: Instant,
    /// The six steps, with no children: those are kept apart.
    steps: Vec<pb::StartStep>,
    /// The hooks of the debug file, in the order they came, one by name.
    hooks: Vec<pb::StartStepChild>,
    /// The servers of the debug file, by name.
    servers: BTreeMap<String, pb::StartStepChild>,
    /// The `mcp_servers` of `system/init`: each name and its status.
    init: Option<Vec<(String, String)>>,
    /// The `system/api_retry` frames, as children of `first_reply`.
    retries: Vec<pb::StartStepChild>,
    /// The four counts of 2.3.
    counts: [u32; 4],
    done: bool,
    total_ms: Option<u64>,
    /// The process of this start, once it runs.
    pub(super) generation: Option<u64>,
    /// The account of the chat when the start began.
    account: String,
    /// The latest steps went to the subscribers at this moment.
    last_sent: Option<Instant>,
    /// A change since then waits to be sent.
    dirty: bool,
    /// A task sends it at the end of the period.
    flush_planned: bool,
    /// `chat.start`, and the span of the step that runs.
    span: tracing::Span,
    step_span: tracing::Span,
}

impl Start {
    /// A start that begins at `now`, with `prepare` running.
    pub(super) fn begin(chat_id: &str, workspace_id: &str, account: &str, host: &str, started_ms: u64, now: Instant) -> Start {
        let start_id = new_id();
        let span = tracing::info_span!("chat.start", chat = %chat_id, workspace = %workspace_id, account = %account, host = %host, start = %start_id);
        let mut steps: Vec<pb::StartStep> = STEP_IDS
            .iter()
            .map(|id| pb::StartStep {
                id: id.to_string(),
                state: pb::StartStepState::Pending as i32,
                ..Default::default()
            })
            .collect();
        steps[PREPARE].state = pb::StartStepState::Running as i32;
        let step_span = step_span(&span, PREPARE);
        Start {
            start_id,
            started_ms,
            started: now,
            steps,
            hooks: Vec::new(),
            servers: BTreeMap::new(),
            init: None,
            retries: Vec::new(),
            counts: [0; 4],
            done: false,
            total_ms: None,
            generation: None,
            account: account.to_string(),
            last_sent: None,
            dirty: false,
            flush_planned: false,
            span,
            step_span,
        }
    }

    fn at(&self, now: Instant) -> u64 {
        u64::try_from(now.saturating_duration_since(self.started).as_millis()).unwrap_or(u64::MAX)
    }

    /// The span of the step that runs, for the work of that step.
    pub(super) fn step_span(&self) -> &tracing::Span {
        &self.step_span
    }

    /// The start began again for another account (2.1): its row and its
    /// span name that one.
    pub(super) fn set_account(&mut self, account: &str) {
        if self.account != account {
            self.account = account.to_string();
            self.span.record("account", tracing::field::display(account));
        }
    }

    /// True once the moment of `step` came (it is `DONE` or `FAILED`).
    pub(super) fn ended(&self, step: usize) -> bool {
        matches!(self.steps[step].state(), pb::StartStepState::Done | pb::StartStepState::Failed)
    }

    /// The moment named for `step` came at `now` (2.2): it is `DONE`, and
    /// so is every step before it that was not yet (a step that never ran
    /// takes no time); the next step runs from now. False when it ended
    /// already.
    pub(super) fn step_ended(&mut self, step: usize, now: Instant) -> bool {
        if self.done || self.ended(step) {
            return false;
        }
        let at = self.at(now);
        for each in &mut self.steps[..=step] {
            match each.state() {
                pb::StartStepState::Running => {}
                pb::StartStepState::Pending => each.offset_ms = at,
                _ => continue,
            }
            each.state = pb::StartStepState::Done as i32;
            each.duration_ms = Some(at.saturating_sub(each.offset_ms));
        }
        if let Some(next) = self.steps.get_mut(step + 1) {
            next.state = pb::StartStepState::Running as i32;
            next.offset_ms = at;
            self.step_span = step_span(&self.span, step + 1);
        } else {
            self.step_span = tracing::Span::none();
        }
        true
    }

    /// The start ends at `now`. `Ok`: `first_reply` is done. Else the step
    /// that runs is `FAILED`, and the steps after it stay `PENDING`.
    fn end(&mut self, outcome: Outcome, now: Instant) {
        if self.done {
            return;
        }
        match outcome {
            Outcome::Ok => {
                self.step_ended(FIRST_REPLY, now);
            }
            Outcome::Failed | Outcome::Stopped => {
                let at = self.at(now);
                if let Some(step) = self.steps.iter_mut().find(|step| step.state() == pb::StartStepState::Running) {
                    step.state = pb::StartStepState::Failed as i32;
                    step.duration_ms = Some(at.saturating_sub(step.offset_ms));
                }
                self.step_span = tracing::Span::none();
            }
        }
        self.done = true;
        self.total_ms = Some(self.at(now));
    }

    /// The agent version once known (2.2, `spawn`). False when the same.
    pub(super) fn set_version(&mut self, version: &str) -> bool {
        if version.is_empty() || self.steps[SPAWN].detail == version {
            return false;
        }
        self.steps[SPAWN].detail = debug_log::cut(version);
        true
    }

    /// A line of the debug file (2.4). A hook or a server named twice is
    /// one child: the later line wins. False when nothing changed.
    pub(super) fn add_line(&mut self, line: DebugLine) -> bool {
        let child = line.child;
        match line.part {
            Part::Hooks => match self.hooks.iter_mut().find(|hook| hook.name == child.name) {
                Some(hook) if *hook == child => false,
                Some(hook) => {
                    *hook = child;
                    true
                }
                None => {
                    self.hooks.push(child);
                    true
                }
            },
            Part::Mcp => self
                .servers
                .insert(child.name.clone(), child.clone())
                .is_none_or(|old| old != child),
        }
    }

    /// The `mcp_servers` of `system/init`: each name and its status.
    pub(super) fn set_init(&mut self, servers: Vec<(String, String)>) {
        let mut counts = [0u32; 4];
        for (_, status) in &servers {
            let at = match status.as_str() {
                "connected" => 0,
                "needs-auth" => 1,
                "failed" => 2,
                _ => 3,
            };
            counts[at] = counts[at].saturating_add(1);
        }
        self.counts = counts;
        self.init = Some(servers);
    }

    pub(super) fn init_seen(&self) -> bool {
        self.init.is_some()
    }

    /// A `system/api_retry` frame (2.2): "Retry <attempt> of <max>",
    /// `retry`, "<error_status> <error>". The error is kept only when it is
    /// a code (letters, digits and `_`), never a free text.
    pub(super) fn add_retry(&mut self, frame: &Value) {
        let number = |key: &str| frame.get(key).and_then(Value::as_u64).map(|n| n.to_string()).unwrap_or_default();
        let error = frame.get("error").and_then(Value::as_str).unwrap_or_default();
        let code = error.chars().all(|c| c.is_ascii_alphanumeric() || c == '_');
        let detail = [number("error_status"), if code { error.to_string() } else { String::new() }]
            .into_iter()
            .filter(|part| !part.is_empty())
            .collect::<Vec<_>>()
            .join(" ");
        self.retries.push(pb::StartStepChild {
            name: format!("Retry {} of {}", number("attempt"), number("max_retries")),
            status: "retry".to_string(),
            duration_ms: None,
            detail: debug_log::cut(&detail),
        });
    }

    /// The children of `mcp` (2.4): the servers of the debug file and of
    /// `system/init`, each with its final status from `system/init` once it
    /// came (`needs-auth` as `needs_auth`); sorted `failed`, `needs_auth`,
    /// `pending`, `connected`, then the others, each group by name.
    fn server_children(&self) -> Vec<pb::StartStepChild> {
        let mut all = self.servers.clone();
        for (name, status) in self.init.iter().flatten() {
            let status = match status.as_str() {
                "needs-auth" => "needs_auth".to_string(),
                other => other.to_string(),
            };
            // The key of the debug file: the name cut as there.
            let name = debug_log::cut(name);
            let child = all.entry(name.clone()).or_insert_with(|| pb::StartStepChild {
                name,
                ..Default::default()
            });
            if status != "failed" {
                child.detail.clear();
            }
            child.status = debug_log::cut(&status);
        }
        let rank = |status: &str| match status {
            "failed" => 0,
            "needs_auth" => 1,
            "pending" => 2,
            "connected" => 3,
            _ => 4,
        };
        let mut children: Vec<pb::StartStepChild> = all.into_values().collect();
        children.sort_by(|a, b| rank(&a.status).cmp(&rank(&b.status)).then_with(|| a.name.cmp(&b.name)));
        children
    }

    /// The whole `StartSteps` of now.
    pub(super) fn to_pb(&self) -> pb::StartSteps {
        let mut steps = self.steps.clone();
        let mut set = |step: usize, mut children: Vec<pb::StartStepChild>| {
            children.truncate(START_CHILDREN_MAX);
            steps[step].children = children;
        };
        set(HOOKS, self.hooks.clone());
        set(MCP, self.server_children());
        set(FIRST_REPLY, self.retries.clone());
        pb::StartSteps {
            start_id: self.start_id.clone(),
            started_ms: self.started_ms,
            steps,
            done: self.done,
            total_ms: self.total_ms,
            mcp_connected: self.counts[0],
            mcp_needs_auth: self.counts[1],
            mcp_failed: self.counts[2],
            mcp_other: self.counts[3],
        }
    }
}

/// The span of the step of the start that runs, for the work of the engine
/// in that step (section 5); none with no start.
pub(super) fn step_now(st: &State) -> tracing::Span {
    st.start.as_ref().map_or_else(tracing::Span::none, |start| start.step_span.clone())
}

/// The span of one step, a child of `chat.start` (section 5).
fn step_span(parent: &tracing::Span, step: usize) -> tracing::Span {
    match step {
        PREPARE => tracing::info_span!(parent: parent, "prepare"),
        SPAWN => tracing::info_span!(parent: parent, "spawn"),
        HOOKS => tracing::info_span!(parent: parent, "hooks"),
        CHECKPOINT => tracing::info_span!(parent: parent, "checkpoint"),
        MCP => tracing::info_span!(parent: parent, "mcp"),
        _ => tracing::info_span!(parent: parent, "first_reply"),
    }
}

/// The row of `chat_start` of steps that ended.
fn row_of(steps: &pb::StartSteps, outcome: Outcome) -> ChatStartRow {
    let ms = |step: usize| steps.steps.get(step).and_then(|step| step.duration_ms);
    ChatStartRow {
        start_id: steps.start_id.clone(),
        agent_version: steps.steps.get(SPAWN).map(|step| step.detail.clone()).unwrap_or_default(),
        started_ms: steps.started_ms,
        total_ms: steps.total_ms.unwrap_or(0),
        prepare_ms: ms(PREPARE),
        spawn_ms: ms(SPAWN),
        hooks_ms: ms(HOOKS),
        checkpoint_ms: ms(CHECKPOINT),
        mcp_ms: ms(MCP),
        first_reply_ms: ms(FIRST_REPLY),
        mcp_connected: steps.mcp_connected,
        mcp_needs_auth: steps.mcp_needs_auth,
        mcp_failed: steps.mcp_failed,
        mcp_other: steps.mcp_other,
        outcome: outcome.name().to_string(),
        steps: prost::Message::encode_to_vec(steps),
        ..Default::default()
    }
}

/// The WARN line of a start above `START_SLOW_WARN` (section 5): its
/// slowest step. `None` for a start that was not slow.
fn slow_line(chat_id: &str, steps: &pb::StartSteps) -> Option<String> {
    let total = steps.total_ms?;
    if u128::from(total) <= START_SLOW_WARN.as_millis() {
        return None;
    }
    let slowest = steps.steps.iter().max_by_key(|step| step.duration_ms.unwrap_or(0))?;
    let seconds = |ms: u64| format!("{:.1}", ms as f64 / 1_000.0);
    Some(format!(
        "start of chat {chat_id} took {} s, slowest: {} {} s",
        seconds(total),
        slowest.id,
        seconds(slowest.duration_ms.unwrap_or(0))
    ))
}

/// The number of a debug file name `claude-<n>.txt`.
fn debug_number(name: &str) -> Option<u64> {
    let digits = name.strip_prefix("claude-")?.strip_suffix(".txt")?;
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

/// The numbers of the debug files of a chat folder.
async fn debug_numbers(folder: &Path) -> std::io::Result<Vec<u64>> {
    let mut numbers = Vec::new();
    let mut entries = match tokio::fs::read_dir(folder).await {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(numbers),
        Err(error) => return Err(error),
    };
    while let Some(entry) = entries.next_entry().await? {
        if let Some(n) = entry.file_name().to_str().and_then(debug_number) {
            numbers.push(n);
        }
    }
    Ok(numbers)
}

/// Section 3: makes the next debug file of a chat folder, empty, mode 0600,
/// with `create_new`: `claude-<n>.txt`, `<n>` 1 + the largest number there.
/// Then deletes `claude-<m>.txt` for every `<m>` ≤ `<n>` − `DEBUG_FILES_KEPT`
/// (a file that cannot be deleted is a WARN line). The error: the start
/// goes on with no debug flags.
pub(super) async fn new_debug_file(folder: &Path) -> std::io::Result<PathBuf> {
    let numbers = debug_numbers(folder).await?;
    let n = numbers.iter().max().copied().unwrap_or(0).saturating_add(1);
    let path = folder.join(format!("claude-{n}.txt"));
    tokio::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&path)
        .await?;
    let kept_from = n.saturating_sub(DEBUG_FILES_KEPT as u64);
    for old in numbers.into_iter().filter(|m| *m <= kept_from) {
        let gone = folder.join(format!("claude-{old}.txt"));
        if let Err(error) = tokio::fs::remove_file(&gone).await {
            tracing::warn!(%error, file = %gone.display(), "an old debug file of Claude could not be deleted");
        }
    }
    Ok(path)
}

/// Section 3: every debug file of a chat folder goes (an archive). A file
/// that cannot be deleted is a WARN line.
async fn remove_debug_files(folder: &Path) {
    let numbers = match debug_numbers(folder).await {
        Ok(numbers) => numbers,
        Err(error) => return tracing::warn!(%error, folder = %folder.display(), "the debug files of a chat could not be listed"),
    };
    for n in numbers {
        let file = folder.join(format!("claude-{n}.txt"));
        if let Err(error) = tokio::fs::remove_file(&file).await {
            tracing::warn!(%error, file = %file.display(), "a debug file of Claude could not be deleted");
        }
    }
    // Claude 2.1.330 also makes a link `latest` to its newest debug file
    // (seen on this Mac, 23 Nov): it goes with them. Only a link is removed.
    let latest = folder.join("latest");
    if let Ok(meta) = tokio::fs::symlink_metadata(&latest).await
        && meta.file_type().is_symlink()
        && let Err(error) = tokio::fs::remove_file(&latest).await
    {
        tracing::warn!(%error, file = %latest.display(), "the link latest of Claude's debug files could not be deleted");
    }
}

#[cfg(test)]
mod latest_tests {
    #[tokio::test]
    async fn e1200_an_archive_takes_claudes_latest_link_and_no_other_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = dir.path();
        std::fs::write(folder.join("claude-1.txt"), b"x").expect("file");
        std::fs::write(folder.join("000001.seg"), b"x").expect("journal");
        std::os::unix::fs::symlink(folder.join("claude-1.txt"), folder.join("latest")).expect("link");
        super::remove_debug_files(folder).await;
        assert!(!folder.join("claude-1.txt").exists());
        assert!(std::fs::symlink_metadata(folder.join("latest")).is_err(), "the link goes");
        assert!(folder.join("000001.seg").exists(), "the journal stays");
        // A plain file named latest is not Claude's link: it stays.
        std::fs::write(folder.join("latest"), b"mine").expect("file");
        super::remove_debug_files(folder).await;
        assert!(folder.join("latest").exists());
    }
}

impl Engine {
    /// Section 3: an archive of the workspace takes every debug file of its
    /// chats. A chat list that cannot be read is a WARN line.
    pub(crate) async fn remove_debug_files_of(&self, workspace_id: &str) {
        let chats = match self.store(|s| s.chats_of(workspace_id)) {
            Ok(chats) => chats,
            Err(error) => {
                return tracing::warn!(%error, workspace = %workspace_id, "the chats of an archive could not be read: their debug files stay");
            }
        };
        for chat in chats {
            remove_debug_files(&self.paths().chat(&chat.chat_id)).await;
        }
    }

    /// A start of a process of a Claude chat begins (2.1): its steps, with
    /// `prepare` running, go to the subscribers at once. `again`: a start
    /// beside the lock ran already, and this one takes over from it (it
    /// began again for another account): its steps go on, under the
    /// account of now. Else a start that is still there was left by a start
    /// that ended in a panic: it failed.
    pub(super) fn start_begins(&self, chat: &Arc<Chat>, st: &mut State, again: bool) {
        match st.start.as_mut() {
            Some(start) if again => return start.set_account(&st.row.account),
            Some(_) => self.end_start(chat, st, Outcome::Failed),
            None => {}
        }
        let host = crate::move_in::host_name();
        st.start = Some(Start::begin(
            &chat.chat_id,
            &chat.workspace_id,
            &st.row.account,
            &host,
            now_ms(),
            Instant::now(),
        ));
        self.start_changed(chat, st);
    }

    /// The moment of `step` came (2.2).
    pub(super) fn start_step(&self, chat: &Arc<Chat>, st: &mut State, step: usize) {
        if st.start.as_mut().is_some_and(|start| start.step_ended(step, Instant::now())) {
            self.start_changed(chat, st);
        }
    }

    /// The prompt of a start left before it was given (2.1): the queue is
    /// empty, no turn runs, and the engine has no prompt of its own to
    /// give. The start is stopped: its debug file is read no more, and the
    /// next prompt, given to the same process, is no part of it.
    pub(super) fn start_without_prompt(&self, chat: &Chat, st: &mut State) {
        if st.queue.is_empty() && st.turn.is_none() && st.again.is_none() && !st.again_accepted() {
            self.end_start(chat, st, Outcome::Stopped);
        }
    }

    /// The steps changed: they go to the subscribers as a transient event,
    /// at most one per `START_STEPS_EVERY`; a change inside the period is
    /// sent at its end, with the steps of then (2.3).
    pub(super) fn start_changed(&self, chat: &Arc<Chat>, st: &mut State) {
        let Some(start) = st.start.as_mut() else { return };
        start.dirty = true;
        let now = Instant::now();
        match start.last_sent {
            Some(last) if now < last + START_STEPS_EVERY => {
                if !start.flush_planned {
                    start.flush_planned = true;
                    let (engine, chat, start_id) = (self.clone(), chat.clone(), start.start_id.clone());
                    tokio::spawn(async move { engine.flush_steps(chat, start_id).await });
                }
            }
            _ => send_steps(chat, start, now),
        }
    }

    /// The end of a period: the latest steps of the start `start_id`, if a
    /// change waits, once a whole period passed since the last ones.
    async fn flush_steps(self, chat: Arc<Chat>, start_id: String) {
        loop {
            let due = {
                let mut st = chat.state.lock().await;
                let Some(start) = st.start.as_mut().filter(|start| start.start_id == start_id) else {
                    return;
                };
                let now = Instant::now();
                match start.last_sent.map(|last| last + START_STEPS_EVERY) {
                    Some(due) if now < due => due,
                    _ => {
                        start.flush_planned = false;
                        if start.dirty {
                            send_steps(&chat, start, now);
                        }
                        return;
                    }
                }
            };
            tokio::time::sleep_until(due.into()).await;
        }
    }

    /// The start ends (2.3): the note `start_steps` with the final steps,
    /// the row of `chat_start`, the INFO line and, for a slow one, the WARN
    /// line (section 5). Nothing when no start runs. An error of the
    /// journal or of the store is logged with its cause.
    pub(super) fn end_start(&self, chat: &Chat, st: &mut State, outcome: Outcome) {
        let Some(mut start) = st.start.take() else { return };
        start.end(outcome, Instant::now());
        let steps = start.to_pb();
        if let Err(error) = self.record(chat, st, Source::Engine, &notes::start_steps(&steps)) {
            tracing::error!(%error, chat = %chat.chat_id, "the steps of a start could not be written to the journal");
        }
        let organization_id = match self
            .workspace(&chat.workspace_id)
            .and_then(|workspace| self.project(&workspace.project_id))
        {
            Ok(project) => project.organization_id,
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, "the organization of a start could not be read");
                String::new()
            }
        };
        let row = ChatStartRow {
            chat_id: chat.chat_id.clone(),
            workspace_id: chat.workspace_id.clone(),
            organization_id,
            agent: st.row.agent.clone(),
            account: start.account.clone(),
            host: crate::move_in::host_name(),
            ..row_of(&steps, outcome)
        };
        if let Err(error) = self.store(|s| s.insert_chat_start(&row)) {
            tracing::error!(%error, chat = %chat.chat_id, start = %row.start_id, "the row of a start could not be stored");
        }
        let _in_start = start.span.enter();
        tracing::info!(
            start = %row.start_id,
            chat = %row.chat_id,
            outcome = %row.outcome,
            total_ms = row.total_ms,
            prepare_ms = row.prepare_ms,
            spawn_ms = row.spawn_ms,
            hooks_ms = row.hooks_ms,
            checkpoint_ms = row.checkpoint_ms,
            mcp_ms = row.mcp_ms,
            first_reply_ms = row.first_reply_ms,
            mcp_connected = row.mcp_connected,
            mcp_needs_auth = row.mcp_needs_auth,
            mcp_failed = row.mcp_failed,
            mcp_other = row.mcp_other,
            agent_version = %row.agent_version,
            "a start of a chat ended"
        );
        if let Some(line) = slow_line(&chat.chat_id, &steps) {
            tracing::warn!("{line}");
        }
    }

    /// A line of the process `generation` of a Claude chat, before it is
    /// recorded (2.2): the first line ends `spawn`; the answer to
    /// `initialize` ends `hooks`; `system/init` ends `mcp`, with the version
    /// and the servers; `system/api_retry` is a child of `first_reply`; the
    /// first `stream_event` or `assistant` after `system/init`, or a
    /// `result`, ends the start, so its note comes before that frame. An
    /// `assistant` frame with an `error` or a `result` with `is_error`
    /// fails it (section 7); a `result` of a turn that the owner
    /// interrupted stops it.
    pub(super) fn start_frame(&self, chat: &Arc<Chat>, st: &mut State, generation: u64, line: &[u8]) {
        let Some(step) = st
            .start
            .as_ref()
            .filter(|start| start.generation == Some(generation))
            .map(|start| start.step_span.clone())
        else {
            return;
        };
        // The frame is handled in the span of the step that it may end
        // (section 5).
        let _in_step = step.enter();
        let now = Instant::now();
        let frame: Value = serde_json::from_slice(line).unwrap_or(Value::Null);
        let text = |value: &Value, key: &str| value.get(key).and_then(Value::as_str).unwrap_or_default().to_string();
        let kind = text(&frame, "type");
        let init_id = st.run.as_ref().map(|run| run.init_id.clone()).unwrap_or_default();
        let interrupted = st.turn.as_ref().is_some_and(|turn| turn.interrupted);
        let Some(start) = st.start.as_mut() else { return };
        let mut changed = start.step_ended(SPAWN, now);
        let end = match (kind.as_str(), text(&frame, "subtype").as_str()) {
            ("control_response", _) => {
                let response = frame.get("response").unwrap_or(&Value::Null);
                if text(response, "subtype") == "success" && !init_id.is_empty() && text(response, "request_id") == init_id {
                    changed |= start.step_ended(HOOKS, now);
                }
                None
            }
            ("system", "init") => {
                let servers = frame
                    .get("mcp_servers")
                    .and_then(Value::as_array)
                    .map(|list| list.iter().map(|server| (text(server, "name"), text(server, "status"))).collect())
                    .unwrap_or_default();
                start.set_init(servers);
                start.set_version(&text(&frame, "claude_code_version"));
                start.step_ended(MCP, now);
                changed = true;
                None
            }
            ("system", "api_retry") => {
                start.add_retry(&frame);
                changed = true;
                None
            }
            ("stream_event", _) if start.init_seen() => Some(Outcome::Ok),
            ("assistant", _) if start.init_seen() => Some(match text(&frame, "error").is_empty() {
                true => Outcome::Ok,
                false => Outcome::Failed,
            }),
            ("result", _) => Some(match frame.get("is_error").and_then(Value::as_bool) == Some(true) {
                false => Outcome::Ok,
                true if interrupted => Outcome::Stopped,
                true => Outcome::Failed,
            }),
            _ => None,
        };
        match end {
            Some(outcome) => self.end_start(chat, st, outcome),
            None if changed => self.start_changed(chat, st),
            None => {}
        }
    }

    /// Reads the debug file of the start `start_id` every `DEBUG_FILE_POLL`
    /// from where it stopped, whole lines, at most `DEBUG_FILE_READ_MAX_BYTES`
    /// in all, until the start ends (2.4). Each line that matches a rule is
    /// a child; nothing of the file goes to a log.
    pub(super) fn watch_debug_file(&self, chat: Arc<Chat>, start_id: String, path: PathBuf) {
        let engine = self.clone();
        tokio::spawn(async move {
            let mut file = match tokio::fs::File::open(&path).await {
                Ok(file) => file,
                Err(error) => return tracing::warn!(%error, chat = %chat.chat_id, "the debug file of a start could not be opened"),
            };
            let mut lines = debug_log::Lines::default();
            let mut read: u64 = 0;
            let mut buffer = vec![0u8; 64 * 1024];
            while read < DEBUG_FILE_READ_MAX_BYTES {
                tokio::time::sleep(DEBUG_FILE_POLL).await;
                let mut found = Vec::new();
                while read < DEBUG_FILE_READ_MAX_BYTES {
                    let room = usize::try_from(DEBUG_FILE_READ_MAX_BYTES - read)
                        .unwrap_or(usize::MAX)
                        .min(buffer.len());
                    match file.read(&mut buffer[..room]).await {
                        Ok(0) => break,
                        Ok(n) => {
                            read += n as u64;
                            found.extend(lines.push(&buffer[..n]).iter().filter_map(|line| debug_log::parse_line(line)));
                        }
                        Err(error) => {
                            return tracing::warn!(%error, chat = %chat.chat_id, "the debug file of a start could not be read");
                        }
                    }
                }
                let mut st = chat.state.lock().await;
                let Some(start) = st.start.as_mut().filter(|start| start.start_id == start_id) else {
                    return;
                };
                let mut changed = false;
                for line in found {
                    changed |= start.add_line(line);
                }
                if changed {
                    engine.start_changed(&chat, &mut st);
                }
            }
        });
    }
}

/// Sends the steps of now as a transient event (`seq` 0, no place).
fn send_steps(chat: &Chat, start: &mut Start, now: Instant) {
    start.last_sent = Some(now);
    start.dirty = false;
    let mut event = pb::AgentEvent {
        ts_ms: now_ms(),
        body: Some(EventBody::StartSteps(start.to_pb())),
        ..Default::default()
    };
    pitwall_agent::notes_events::bound(&mut event);
    // No subscriber is no error.
    let _ = chat.events.send(event);
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    fn states(steps: &pb::StartSteps) -> Vec<(&str, pb::StartStepState, u64, Option<u64>)> {
        steps
            .steps
            .iter()
            .map(|step| (step.id.as_str(), step.state(), step.offset_ms, step.duration_ms))
            .collect()
    }

    fn server(name: &str, status: &str, duration_ms: Option<u64>, detail: &str) -> DebugLine {
        DebugLine {
            part: Part::Mcp,
            child: pb::StartStepChild {
                name: name.into(),
                status: status.into(),
                duration_ms,
                detail: detail.into(),
            },
        }
    }

    #[test]
    fn e1201_the_steps_run_one_after_the_other_and_a_skipped_one_takes_no_time() {
        let t0 = Instant::now();
        let ms = |n: u64| t0 + Duration::from_millis(n);
        let mut start = Start::begin("c", "w", "a", "h", 5_000, t0);
        use pb::StartStepState::{Done, Failed, Pending, Running};
        assert_eq!(
            states(&start.to_pb())[..2],
            [("prepare", Running, 0, None), ("spawn", Pending, 0, None)]
        );
        assert!(start.step_ended(PREPARE, ms(100)));
        assert!(start.step_ended(SPAWN, ms(400)));
        assert!(!start.step_ended(SPAWN, ms(500)), "once");
        // `hooks` never ran on its own: the answer came with `checkpoint`.
        assert!(start.step_ended(CHECKPOINT, ms(900)));
        let now = start.to_pb();
        assert_eq!(
            states(&now),
            [
                ("prepare", Done, 0, Some(100)),
                ("spawn", Done, 100, Some(300)),
                ("hooks", Done, 400, Some(500)),
                ("checkpoint", Done, 900, Some(0)),
                ("mcp", Running, 900, None),
                ("first_reply", Pending, 0, None),
            ]
        );
        assert!(!now.done && now.total_ms.is_none());
        start.end(Outcome::Failed, ms(1_500));
        let end = start.to_pb();
        assert_eq!(
            states(&end)[4..],
            [("mcp", Failed, 900, Some(600)), ("first_reply", Pending, 0, None)]
        );
        assert_eq!((end.done, end.total_ms, end.started_ms), (true, Some(1_500), 5_000));
        let row = row_of(&end, Outcome::Failed);
        assert_eq!(
            (row.prepare_ms, row.hooks_ms, row.mcp_ms, row.first_reply_ms, row.outcome.as_str()),
            (Some(100), Some(500), Some(600), None, "failed")
        );
        assert_eq!(<pb::StartSteps as prost::Message>::decode(&row.steps[..]).expect("the blob"), end);
    }

    #[test]
    fn e1201_servers_take_their_final_status_from_init_and_are_sorted() {
        let mut start = Start::begin("c", "w", "a", "h", 0, Instant::now());
        assert!(start.add_line(server("zeta", "pending", None, "")));
        assert!(start.add_line(server("zeta", "connected", Some(12), "")), "the later line wins");
        assert!(
            !start.add_line(server("zeta", "connected", Some(12), "")),
            "the same line changes nothing"
        );
        start.add_line(server("pencil", "failed", Some(53), "ENOENT"));
        start.add_line(server("slow", "pending", None, ""));
        start.add_line(server("odd", "failed", Some(5), "EIO"));
        let init = |list: &[(&str, &str)]| list.iter().map(|(name, status)| (name.to_string(), status.to_string())).collect();
        start.set_init(init(&[
            ("zeta", "connected"),
            ("pencil", "failed"),
            ("slow", "pending"),
            ("odd", "connected"),
            ("gmail", "needs-auth"),
            ("off", "disabled"),
        ]));
        let steps = start.to_pb();
        let mcp: Vec<(&str, &str, Option<u64>, &str)> = steps.steps[MCP]
            .children
            .iter()
            .map(|child| (child.name.as_str(), child.status.as_str(), child.duration_ms, child.detail.as_str()))
            .collect();
        assert_eq!(
            mcp,
            [
                ("pencil", "failed", Some(53), "ENOENT"),
                ("gmail", "needs_auth", None, ""),
                ("slow", "pending", None, ""),
                ("odd", "connected", Some(5), ""),
                ("zeta", "connected", Some(12), ""),
                ("off", "disabled", None, ""),
            ]
        );
        assert_eq!(
            (steps.mcp_connected, steps.mcp_needs_auth, steps.mcp_failed, steps.mcp_other),
            (2, 1, 1, 2)
        );
    }

    #[test]
    fn e1201_a_retry_is_a_child_of_first_reply_with_no_free_text() {
        let mut start = Start::begin("c", "w", "a", "h", 0, Instant::now());
        start.add_retry(&serde_json::json!({ "attempt": 1, "max_retries": 10, "error_status": 401, "error": "authentication_failed" }));
        start.add_retry(&serde_json::json!({ "attempt": 2, "max_retries": 10, "error_status": 529, "error": "see https://x" }));
        let retries = start.to_pb().steps[FIRST_REPLY].children.clone();
        assert_eq!(
            retries
                .iter()
                .map(|child| (child.name.as_str(), child.status.as_str(), child.detail.as_str()))
                .collect::<Vec<_>>(),
            [
                ("Retry 1 of 10", "retry", "401 authentication_failed"),
                ("Retry 2 of 10", "retry", "529")
            ]
        );
    }

    #[test]
    fn e1201_children_stop_at_the_limit_and_the_counts_stay_exact() {
        let mut start = Start::begin("c", "w", "a", "h", 0, Instant::now());
        let names: Vec<String> = (0..START_CHILDREN_MAX + 5).map(|n| format!("s{n:04}")).collect();
        start.set_init(names.iter().map(|name| (name.clone(), "failed".to_string())).collect());
        let steps = start.to_pb();
        assert_eq!(steps.steps[MCP].children.len(), START_CHILDREN_MAX);
        assert_eq!(steps.mcp_failed as usize, START_CHILDREN_MAX + 5);
    }

    #[test]
    fn e1201_the_slow_line_names_the_slowest_step() {
        let t0 = Instant::now();
        let mut start = Start::begin("c", "w", "a", "h", 0, t0);
        start.step_ended(HOOKS, t0 + Duration::from_millis(3_000));
        start.step_ended(MCP, t0 + Duration::from_millis(15_000));
        assert_eq!(slow_line("c1", &start.to_pb()), None, "not ended");
        start.end(Outcome::Ok, t0 + START_SLOW_WARN + Duration::from_millis(100));
        assert_eq!(
            slow_line("c1", &start.to_pb()).as_deref(),
            Some("start of chat c1 took 15.1 s, slowest: checkpoint 12.0 s")
        );
        let mut fast = Start::begin("c", "w", "a", "h", 0, t0);
        fast.end(Outcome::Ok, t0 + START_SLOW_WARN);
        assert_eq!(slow_line("c1", &fast.to_pb()), None);
    }

    /// A server whose name is longer than a child's text is one child: the
    /// debug file gives it cut, `system/init` whole.
    #[test]
    fn e1201_a_long_server_name_is_one_child_from_both_sources() {
        let long = "s".repeat(pitwall_core::limits::START_CHILD_TEXT_MAX_BYTES + 50);
        let mut start = Start::begin("c", "w", "a", "h", 0, Instant::now());
        let line = format!("t [DEBUG] MCP server \"{long}\": Successfully connected (transport: stdio) in 9ms");
        start.add_line(debug_log::parse_line(&line).expect("a child"));
        start.set_init(vec![(long.clone(), "connected".to_string())]);
        let children = start.to_pb().steps[MCP].children.clone();
        assert_eq!(children.len(), 1, "{children:?}");
        assert_eq!((children[0].status.as_str(), children[0].duration_ms), ("connected", Some(9)));
    }

    #[test]
    fn e1201_a_start_that_begins_again_takes_the_account_of_now() {
        let mut start = Start::begin("c", "w", "a", "h", 0, Instant::now());
        start.set_account("b");
        assert_eq!(start.account, "b");
    }

    /// A start that is still there when the next one begins, with no start
    /// beside the lock (the task of a start ended in a panic, and its guard
    /// freed `starting` only), failed; the new start is one of its own.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1201_a_start_left_by_a_panic_fails_when_the_next_one_begins() {
        let w = super::super::world::claude_world::ClaudeWorld::new().await;
        let engine = &w.c.w.engine;
        let created = w.claude_chat().await;
        let chat = engine.chat(&created.chat_id).expect("the chat");
        let left = Start::begin(&chat.chat_id, &chat.workspace_id, "a", "h", now_ms(), Instant::now());
        let left_id = left.start_id.clone();
        {
            let mut st = chat.state.lock().await;
            assert!(st.starting.is_none() && st.run.is_none());
            st.start = Some(left);
        }
        // The two starts are told apart by their start time.
        tokio::time::sleep(Duration::from_millis(5)).await;
        w.c.send(&chat.chat_id, "one").await;
        w.c.turns(&chat.chat_id, 1).await;
        let rows = engine.store(|s| s.chat_starts(&chat.chat_id, 10)).expect("the starts");
        let seen: Vec<(bool, &str)> = rows.iter().map(|row| (row.start_id == left_id, row.outcome.as_str())).collect();
        assert_eq!(seen, [(false, "ok"), (true, "failed")], "newest first");
    }

    /// The debug file is made before the last check of a stop (section 3):
    /// it is there when the start waits right before that check, and a stop
    /// that counts then starts no process. The start is stopped.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1201_the_debug_file_is_made_before_the_last_check_of_a_stop() {
        use std::future::Future;
        use std::pin::pin;

        let w = super::super::world::claude_world::ClaudeWorld::new().await;
        let engine = &w.c.w.engine;
        let chat = w.claude_chat().await;
        *engine.chats().pause.at.lock().expect("the hook") = Some("claude:spawn");
        w.c.send(&chat.chat_id, "one").await;
        tokio::time::timeout(Duration::from_secs(60), engine.chats().pause.reached.notified())
            .await
            .expect("the start came to the spawn");
        let folder = w.c.w.top.join("root/state/chats").join(&chat.chat_id);
        assert!(folder.join("claude-1.txt").exists(), "made before the last check");
        // The stop counts, then waits for the lock that the start holds.
        let mut stop = pin!(engine.stop_chat(&chat.chat_id));
        let waits = std::future::poll_fn(|cx| std::task::Poll::Ready(stop.as_mut().poll(cx).is_pending())).await;
        assert!(waits, "the stop waits for the lock of the chat");
        engine.chats().pause.go.notify_one();
        stop.await.expect("stop_chat");
        tokio::time::sleep(Duration::from_millis(1500)).await;
        assert!(w.claude_starts().is_empty(), "a Claude process started after the stop");
        let rows = engine.store(|s| s.chat_starts(&chat.chat_id, 10)).expect("the starts");
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].outcome, "stopped");
    }

    #[tokio::test]
    async fn e1201_debug_files_are_made_new_with_mode_0600_and_three_are_kept() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp dir");
        std::fs::write(dir.path().join("claude-x.txt"), "not a number").expect("write");
        std::fs::write(dir.path().join("000001.seg"), "journal").expect("write");
        let mut made = Vec::new();
        for _ in 0..5 {
            made.push(new_debug_file(dir.path()).await.expect("a debug file"));
        }
        assert_eq!(made[0], dir.path().join("claude-1.txt"));
        assert_eq!(made[4], dir.path().join("claude-5.txt"));
        let meta = std::fs::metadata(&made[4]).expect("meta");
        assert_eq!((meta.len(), meta.permissions().mode() & 0o777), (0, 0o600));
        let mut left: Vec<String> = std::fs::read_dir(dir.path())
            .expect("list")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        left.sort();
        assert_eq!(left, ["000001.seg", "claude-3.txt", "claude-4.txt", "claude-5.txt", "claude-x.txt"]);
        // The largest number counts, not the count.
        std::fs::remove_file(dir.path().join("claude-3.txt")).expect("remove");
        assert_eq!(new_debug_file(dir.path()).await.expect("next"), dir.path().join("claude-6.txt"));
        remove_debug_files(dir.path()).await;
        let mut left: Vec<String> = std::fs::read_dir(dir.path())
            .expect("list")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        left.sort();
        assert_eq!(
            left,
            ["000001.seg", "claude-x.txt"],
            "an archive takes every debug file and nothing else"
        );
    }
}
