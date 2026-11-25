//! Card E11 (lead). What the commands of the tool `pitwall` share: the root,
//! the connection as the device `cli`, and the terminal commands.
//! CONTRACTS.md section 9.3.

use std::path::PathBuf;

use pitwall_core::{BUILD, Paths};
use pitwall_net::carrier::CarrierError;
use pitwall_net::client::{Client, ClientError, Credentials, Incoming};
use pitwall_net::devices::CLI_DEVICE_ID;
use pitwall_protocol::frame::FLAG_SNAPSHOT;
use pitwall_protocol::ids::StreamName;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_term::screen::Screen;

/// The handle of the one subscription that a command of the tool makes.
const HANDLE: u16 = 1;

/// The root when `--root` is not given: `/opt/pitwall` when that folder
/// exists, else `~/.pitwall`.
pub fn default_root() -> PathBuf {
    let stable = PathBuf::from("/opt/pitwall");
    if stable.is_dir() {
        return stable;
    }
    PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".pitwall")
}

// ponytail: 3 seconds, fixed. An engine writes its token within
// milliseconds of its socket, also on a loaded Mac.
const TOKEN_TRIES: u32 = 60;
const TOKEN_TRY: std::time::Duration = std::time::Duration::from_millis(50);

/// Connects to the engine of a root on its local socket, as the device `cli`.
/// The engine writes the token of that device to `state/cli.token` at its
/// start.
pub async fn connect(paths: &Paths) -> Result<Client, ClientError> {
    let file = paths.cli_token();
    // An engine that starts has its socket a moment before it has written
    // the token: with a socket and no token, wait for the token.
    let mut tries = 0;
    while tries < TOKEN_TRIES && !file.exists() && paths.socket().exists() {
        tokio::time::sleep(TOKEN_TRY).await;
        tries += 1;
    }
    let token = std::fs::read_to_string(&file).map_err(|error| {
        CarrierError::Io(std::io::Error::new(
            error.kind(),
            format!(
                "the token of the tool at {} cannot be read ({error}). Does an engine run on this root?",
                file.display()
            ),
        ))
    })?;
    let credentials = Credentials {
        device_id: CLI_DEVICE_ID.to_string(),
        token: token.trim().to_string(),
        build: BUILD.to_string(),
    };
    Client::connect_local(&paths.socket(), &credentials)
        .await
        .map_err(|error| match error {
            ClientError::Carrier(CarrierError::Io(io))
                if matches!(io.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused) =>
            {
                let text = format!("no engine runs on the root {} ({io})", paths.root().display());
                ClientError::Carrier(CarrierError::Io(std::io::Error::new(io.kind(), text)))
            }
            other => other,
        })
}

/// The terminal whose ID starts with `start`. An error when none fits, and
/// an error that names every one that fits when more than one does.
pub fn pick_terminal(terminals: &[pb::TerminalInfo], start: &str) -> Result<pb::TerminalInfo, String> {
    let fits: Vec<&pb::TerminalInfo> = terminals.iter().filter(|t| t.terminal_id.starts_with(start)).collect();
    match fits.as_slice() {
        [] => Err(format!("no terminal starts with {start}")),
        [one] => Ok((*one).clone()),
        many => Err(format!(
            "{start} fits {} terminals: {}",
            many.len(),
            many.iter().map(|t| t.terminal_id.as_str()).collect::<Vec<_>>().join(", ")
        )),
    }
}

/// Every terminal of the engine, oldest first.
pub async fn terminals(client: &mut Client) -> Result<Vec<pb::TerminalInfo>, String> {
    match run(client, Body::ListTerminals(pb::ListTerminals {})).await? {
        Outcome::Terminals(list) => Ok(list.terminals),
        other => Err(format!("the engine answered {other:?}")),
    }
}

/// The terminal that `start` names.
pub async fn find(client: &mut Client, start: &str) -> Result<pb::TerminalInfo, String> {
    pick_terminal(&terminals(client).await?, start)
}

/// Opens a terminal in `folder` (the home folder when it is empty) with the
/// default size.
pub async fn open(client: &mut Client, folder: &str) -> Result<pb::TerminalInfo, String> {
    let body = Body::OpenTerminal(pb::OpenTerminal {
        folder: folder.to_string(),
        cols: 0,
        rows: 0,
        ..Default::default()
    });
    match run(client, body).await? {
        Outcome::Terminal(info) => Ok(info),
        other => Err(format!("the engine answered {other:?}")),
    }
}

/// Closes a terminal.
pub async fn close(client: &mut Client, terminal_id: &str) -> Result<(), String> {
    let body = Body::CloseTerminal(pb::CloseTerminal {
        terminal_id: terminal_id.to_string(),
    });
    run(client, body).await.map(|_| ())
}

/// Sends `text` and a line end (the Return key, a carriage return) to a
/// terminal. It returns when the engine has read the input.
pub async fn input(client: &mut Client, terminal_id: &str, text: &str) -> Result<(), String> {
    let (reset, _) = subscribe(client, terminal_id).await?;
    let mut bytes = text.as_bytes().to_vec();
    bytes.push(b'\r');
    client.input(HANDLE, reset.epoch, &bytes).await.map_err(text_of)?;
    // The engine reads the frames of one connection in order, so the pong
    // says that the input was read. A refused input arrives before the pong.
    client.ping().await.map_err(text_of)?;
    client.unsubscribe(HANDLE).await.map_err(text_of)?;
    client.ping().await.map_err(text_of)?;
    while let Ok(Some(incoming)) = tokio::time::timeout(std::time::Duration::ZERO, client.next())
        .await
        .unwrap_or(Ok(None))
    {
        if let Incoming::Message(pb::HostMessage {
            body: Some(FromHost::StreamError(error)),
        }) = incoming
        {
            let error = error.error.unwrap_or_default();
            return Err(format!("the input was refused: {}", error.message));
        }
    }
    Ok(())
}

/// The visible screen of a terminal as plain text.
pub async fn read(client: &mut Client, terminal_id: &str) -> Result<String, String> {
    let (_, snapshot) = subscribe(client, terminal_id).await?;
    Ok(snapshot)
}

/// Subscribes to a terminal with no position and reads the reset and its
/// snapshot. The second value is the screen of the snapshot as plain text.
async fn subscribe(client: &mut Client, terminal_id: &str) -> Result<(pb::ResumeReset, String), String> {
    client
        .subscribe(HANDLE, &StreamName::Terminal(terminal_id.to_string()), None)
        .await
        .map_err(text_of)?;
    let (reset, state) = loop {
        match client.next().await.map_err(text_of)?.ok_or("the engine closed the connection")? {
            Incoming::Message(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) if reset.handle == u32::from(HANDLE) => match reset.state.clone() {
                Some(pb::resume_reset::State::Terminal(state)) => break (reset, state),
                other => return Err(format!("the reset of a terminal stream holds {other:?}")),
            },
            Incoming::Message(pb::HostMessage {
                body: Some(FromHost::StreamError(error)),
            }) if error.handle == u32::from(HANDLE) => {
                return Err(error.error.unwrap_or_default().message);
            }
            _ => {}
        }
    };
    let size = |n: u32| {
        u16::try_from(n)
            .ok()
            .filter(|n| *n > 0)
            .ok_or(format!("the reset holds the size {n}"))
    };
    let mut screen = Screen::new(size(state.cols)?, size(state.rows)?);
    let mut left = state.snapshot_bytes;
    while left > 0 {
        match client.next().await.map_err(text_of)?.ok_or("the engine closed the connection")? {
            Incoming::Output { header, payload } if header.stream == HANDLE && header.flags & FLAG_SNAPSHOT != 0 => {
                left = left.saturating_sub(payload.len() as u64);
                screen.process(&payload);
            }
            Incoming::Output { header, .. } if header.stream == HANDLE => {
                return Err("the engine sent output before the end of the snapshot".to_string());
            }
            _ => {}
        }
    }
    Ok((reset, screen.text()))
}

/// Runs one command. An `error` result becomes the error text.
async fn run(client: &mut Client, body: Body) -> Result<Outcome, String> {
    match client.command(body).await.map_err(text_of)?.result {
        Some(Outcome::Error(error)) => Err(error.message),
        Some(outcome) => Ok(outcome),
        None => Err("the engine sent a result with nothing in it".to_string()),
    }
}

/// The text of a client error, for one line on stderr.
pub fn text_of(error: ClientError) -> String {
    match error {
        // A host of protocol 1 sends no range (CONTRACTS-7.md 2.1 rule 3).
        ClientError::Rejected(reject) if reject.code == pb::RejectCode::UpdateRequired as i32 && reject.protocol_max == 0 => {
            "Update the host: it runs an older Bastion.".to_string()
        }
        ClientError::Rejected(reject) => format!("the engine refused the connection: {}", reject.message),
        ClientError::Carrier(CarrierError::Io(error)) => error.to_string(),
        other => other.to_string(),
    }
}

// ------------------------------------------------------------------ part 2
// Projects and workspaces from the command line (CONTRACTS-2.md section 5).
// For tests with no app, and for the owner when the app is broken.

/// Runs one command of part 2 and returns what the engine answered.
pub async fn command(client: &mut Client, body: Body) -> Result<Outcome, String> {
    run(client, body).await
}

/// The state of the `host` stream of this moment.
pub async fn host_snapshot(client: &mut Client) -> Result<pb::HostSnapshot, String> {
    client.subscribe(HANDLE, &StreamName::Host, None).await.map_err(text_of)?;
    let snapshot = loop {
        match client.next().await.map_err(text_of)?.ok_or("the engine closed the connection")? {
            Incoming::Message(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) if reset.handle == u32::from(HANDLE) => match reset.state {
                Some(pb::resume_reset::State::Host(host)) => break host.snapshot.unwrap_or_default(),
                other => return Err(format!("the reset of the host stream holds {other:?}")),
            },
            Incoming::Message(pb::HostMessage {
                body: Some(FromHost::StreamError(error)),
            }) if error.handle == u32::from(HANDLE) => return Err(error.error.unwrap_or_default().message),
            _ => {}
        }
    };
    client.unsubscribe(HANDLE).await.map_err(text_of)?;
    Ok(snapshot)
}

/// The state of the `git:` stream of a workspace: the first one, or with
/// `fetched` the first one after a fetch ended.
pub async fn git_state(client: &mut Client, workspace_id: &str, fetched: bool) -> Result<pb::GitState, String> {
    // A handle is used one time in a connection: `host_snapshot` took `HANDLE`.
    const GIT_HANDLE: u16 = HANDLE + 1;
    let stream = StreamName::Git(workspace_id.to_string());
    client.subscribe(GIT_HANDLE, &stream, None).await.map_err(text_of)?;
    let state = loop {
        let state = match client.next().await.map_err(text_of)?.ok_or("the engine closed the connection")? {
            Incoming::Message(pb::HostMessage {
                body: Some(FromHost::ResumeReset(reset)),
            }) if reset.handle == u32::from(GIT_HANDLE) => match reset.state {
                Some(pb::resume_reset::State::Git(git)) => git.state.unwrap_or_default(),
                other => return Err(format!("the reset of the git stream holds {other:?}")),
            },
            Incoming::Message(pb::HostMessage {
                body: Some(FromHost::GitEvent(event)),
            }) if event.handle == u32::from(GIT_HANDLE) => event.state.unwrap_or_default(),
            Incoming::Message(pb::HostMessage {
                body: Some(FromHost::StreamError(error)),
            }) if error.handle == u32::from(GIT_HANDLE) => return Err(error.error.unwrap_or_default().message),
            _ => continue,
        };
        if !fetched || state.no_origin || state.fetched_ms > 0 || !state.fetch_error.is_empty() {
            break state;
        }
    };
    client.unsubscribe(GIT_HANDLE).await.map_err(text_of)?;
    Ok(state)
}

/// The folder token of a path of this host, found as the folder picker of
/// the app finds it: up from the home folder to the top of the disk, then
/// down by the names. A name that starts with a dot is not listed, so a
/// path through one cannot be named this way.
pub async fn folder_token(client: &mut Client, path: &std::path::Path) -> Result<String, String> {
    let list = |token: String| Body::ListFolder(pb::ListFolder { folder_token: token });
    let folder = |outcome: Outcome| match outcome {
        Outcome::Folder(folder) => Ok(folder),
        other => Err(format!("the engine answered {other:?}")),
    };
    let mut here = folder(run(client, list(String::new())).await?)?;
    while !here.parent_token.is_empty() {
        here = folder(run(client, list(here.parent_token.clone())).await?)?;
    }
    for part in path.components() {
        let std::path::Component::Normal(name) = part else { continue };
        let name = name.to_string_lossy();
        let entry = here
            .entries
            .iter()
            .find(|entry| entry.name == name)
            .ok_or(format!("no folder {name} on the way to {}", path.display()))?;
        here = folder(run(client, list(entry.folder_token.clone())).await?)?;
    }
    Ok(here.folder_token)
}

// ------------------------------------------------------------------ part 3
// Chats from the command line (CONTRACTS-3.md section 11). For tests with
// no app, and for the owner when the app is broken.

/// The handle of the `session:` subscription. A handle is used one time in
/// a connection, and `host_snapshot` took `HANDLE`.
const SESSION_HANDLE: u16 = HANDLE + 2;

/// The words of an enum value of the schema after its prefix, in lower case.
fn word(name: &str, prefix: &str) -> String {
    name.trim_start_matches(prefix).to_lowercase()
}

/// A text on one line, at most 200 characters.
fn short(text: &str) -> String {
    let line: String = text.chars().map(|c| if c.is_control() { ' ' } else { c }).take(200).collect();
    line.trim().to_string()
}

fn first_text(blocks: &[pb::PromptBlock]) -> String {
    use pb::prompt_block::Block;
    let parts: Vec<String> = blocks
        .iter()
        .filter_map(|block| match &block.block {
            Some(Block::Text(text)) => Some(text.clone()),
            Some(Block::Attachment(attachment)) => Some(format!("[{}]", attachment.path)),
            None => None,
        })
        .collect();
    short(&parts.join(" "))
}

fn item_text(item: &Option<pb::Item>) -> String {
    let Some(item) = item else { return String::new() };
    let kind = word(item.kind().as_str_name(), "ITEM_KIND_");
    match item.kind() {
        pb::ItemKind::UserMessage => format!("{kind}  {}", first_text(&item.blocks)),
        pb::ItemKind::ToolCall => format!(
            "{kind}  {} {}  {}  {}",
            item.name,
            word(item.status().as_str_name(), "TOOL_STATUS_"),
            item.title,
            short(&item.output)
        ),
        _ => format!("{kind}  {}", short(&item.text)),
    }
}

/// Seconds with one decimal.
fn seconds(ms: u64) -> String {
    format!("{:.1}", ms as f64 / 1_000.0)
}

/// The steps of a start in one line: each step and its seconds (`!` for a
/// failed step, `…` for the one that runs), the total once done, and the
/// MCP counts.
fn steps_text(start: &pb::StartSteps) -> String {
    let steps: Vec<String> = start
        .steps
        .iter()
        .filter(|step| step.state() != pb::StartStepState::Pending)
        .map(|step| {
            let time = step.duration_ms.map(seconds).unwrap_or_else(|| "…".to_string());
            let failed = if step.state() == pb::StartStepState::Failed { "!" } else { "" };
            format!("{} {time}{failed}", step.id)
        })
        .collect();
    let total = match start.total_ms {
        Some(total) if start.done => format!("{} s", seconds(total)),
        _ => "running".to_string(),
    };
    format!(
        "{total}  {}  mcp {}/{}/{}/{}",
        steps.join(" · "),
        start.mcp_connected,
        start.mcp_needs_auth,
        start.mcp_failed,
        start.mcp_other
    )
}

/// The step ids of a start, in the order of the columns of `chat timings`.
const STEP_IDS: [&str; 6] = ["prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply"];

/// `pitwall chat timings` (CONTRACTS-12.md section 6): a head line, then one
/// row per start, oldest first: the start time (`time` gives it), each
/// step's seconds with one decimal (empty when it has none), the total, the
/// MCP counts and the outcome.
pub fn timings_lines(starts: &[pb::ChatStart], time: impl Fn(u64) -> String) -> Vec<String> {
    let mut sorted: Vec<&pb::ChatStart> = starts.iter().collect();
    sorted.sort_by_key(|start| start.steps.as_ref().map(|steps| steps.started_ms).unwrap_or(0));
    let mut lines = vec![format!(
        "{:<27} {:>7} {:>6} {:>6} {:>10} {:>6} {:>11} {:>7} {:>9} {:>10} {:>6} {:>5}  outcome",
        "start", "prepare", "spawn", "hooks", "checkpoint", "mcp", "first_reply", "total", "connected", "needs_auth", "failed", "other"
    )];
    for start in sorted {
        let steps = start.steps.clone().unwrap_or_default();
        let step = |id: &str| {
            steps
                .steps
                .iter()
                .find(|step| step.id == id)
                .and_then(|step| step.duration_ms)
                .map(seconds)
                .unwrap_or_default()
        };
        let [prepare, spawn, hooks, checkpoint, mcp, first_reply] = STEP_IDS.map(step);
        lines.push(format!(
            "{:<27} {prepare:>7} {spawn:>6} {hooks:>6} {checkpoint:>10} {mcp:>6} {first_reply:>11} {:>7} {:>9} {:>10} {:>6} {:>5}  {}",
            time(steps.started_ms),
            steps.total_ms.map(seconds).unwrap_or_default(),
            steps.mcp_connected,
            steps.mcp_needs_auth,
            steps.mcp_failed,
            steps.mcp_other,
            start.outcome
        ));
    }
    lines
}

/// `pitwall starts` (CONTRACTS-12.md section 6): a head line, then one row
/// per start, the slowest first: the chat, the start time, the total, the
/// slowest step with its seconds, and the MCP counts.
pub fn starts_lines(starts: &[pb::ChatStart], time: impl Fn(u64) -> String) -> Vec<String> {
    let total = |start: &pb::ChatStart| start.steps.as_ref().and_then(|steps| steps.total_ms).unwrap_or(0);
    let mut sorted: Vec<&pb::ChatStart> = starts.iter().collect();
    sorted.sort_by_key(|start| std::cmp::Reverse(total(start)));
    let mut lines = vec![format!(
        "{:<36}  {:<27} {:>7}  {:<20} {:>9} {:>10} {:>6} {:>5}",
        "chat", "start", "total", "slowest", "connected", "needs_auth", "failed", "other"
    )];
    for start in sorted {
        let steps = start.steps.clone().unwrap_or_default();
        let slowest = steps
            .steps
            .iter()
            .filter(|step| step.duration_ms.is_some())
            .max_by_key(|step| step.duration_ms.unwrap_or(0))
            .map(|step| format!("{} {}", step.id, seconds(step.duration_ms.unwrap_or(0))))
            .unwrap_or_default();
        lines.push(format!(
            "{:<36}  {:<27} {:>7}  {slowest:<20} {:>9} {:>10} {:>6} {:>5}",
            start.chat_id,
            time(steps.started_ms),
            seconds(total(start)),
            steps.mcp_connected,
            steps.mcp_needs_auth,
            steps.mcp_failed,
            steps.mcp_other
        ));
    }
    lines
}

/// One line for one stored event of a chat: its number, its kind, and the
/// short text that is of use.
pub fn event_line(event: &pb::AgentEvent) -> String {
    use pb::agent_event::Body as Event;
    let (kind, text) = match &event.body {
        Some(Event::SessionStarted(started)) => ("session_started", format!("{}  {}", started.agent_version, started.model)),
        Some(Event::SessionState(state)) => ("session_state", word(state.state().as_str_name(), "SESSION_STATE_")),
        Some(Event::TurnStarted(started)) => ("turn_started", format!("turn {}  prompt {}", event.turn_id, started.prompt_id)),
        Some(Event::Prompt(prompt)) => (
            "prompt",
            format!(
                "{}  {}  {}",
                word(prompt.state().as_str_name(), "PROMPT_STATE_"),
                prompt.prompt_id,
                first_text(&prompt.blocks)
            ),
        ),
        Some(Event::ItemStarted(started)) => ("item_started", item_text(&started.item)),
        Some(Event::ItemDelta(delta)) => ("item_delta", short(&delta.text)),
        Some(Event::ItemUpdated(updated)) => ("item_updated", item_text(&updated.item)),
        Some(Event::ItemCompleted(completed)) => ("item_completed", item_text(&completed.item)),
        Some(Event::ApprovalRequested(requested)) => (
            "approval_requested",
            format!(
                "{}  {}  {}",
                requested.request_id,
                requested.tool_name,
                short(&requested.description)
            ),
        ),
        Some(Event::ApprovalResolved(resolved)) => (
            "approval_resolved",
            format!(
                "{}  {} by {}",
                resolved.request_id,
                word(resolved.outcome().as_str_name(), "APPROVAL_OUTCOME_"),
                word(resolved.by().as_str_name(), "APPROVAL_BY_")
            ),
        ),
        Some(Event::UsageUpdated(usage)) => (
            "usage_updated",
            match usage.context_used {
                Some(used) => format!("context {used}  {}", usage.model),
                None => usage
                    .turn
                    .iter()
                    .map(|model| {
                        format!(
                            "{} in {} out {}",
                            model.model,
                            model.input_new.unwrap_or(0),
                            model.output.unwrap_or(0)
                        )
                    })
                    .collect::<Vec<_>>()
                    .join(", "),
            },
        ),
        Some(Event::RatelimitUpdated(limits)) => (
            "ratelimit_updated",
            limits
                .windows
                .iter()
                .map(|window| match window.used_percent {
                    Some(used) => format!("{} {used:.0}% {}", window.id, window.status),
                    None => format!("{} {}", window.id, window.status),
                })
                .collect::<Vec<_>>()
                .join(", "),
        ),
        Some(Event::Notice(notice)) => (
            "notice",
            format!("{}  {}", word(notice.level().as_str_name(), "NOTICE_LEVEL_"), short(&notice.text)),
        ),
        Some(Event::TurnCompleted(completed)) => (
            "turn_completed",
            format!(
                "{}  {}  {}",
                word(completed.status().as_str_name(), "TURN_STATUS_"),
                completed.error_category,
                short(&completed.error_message)
            )
            .trim()
            .to_string(),
        ),
        Some(Event::SessionExited(exited)) => (
            "session_exited",
            format!(
                "{}  {}{}",
                exited.reason,
                exited.code.map(|code| format!("status {code}")).unwrap_or_default(),
                exited.signal
            ),
        ),
        Some(Event::Checkpoint(checkpoint)) if checkpoint.restored => (
            "checkpoint",
            format!("restored to {}  saved as {}", checkpoint.n, checkpoint.saved_as),
        ),
        Some(Event::Checkpoint(checkpoint)) => (
            "checkpoint",
            format!("{}  {}", checkpoint.n, word(checkpoint.kind().as_str_name(), "CHECKPOINT_KIND_")),
        ),
        Some(Event::Raw(raw)) => ("raw", raw.native_type.clone()),
        Some(Event::NestedRun(run)) => ("nested_run", format!("{}  {}  {}", run.chat_id, run.agent, short(&run.title))),
        // CONTRACTS-12.md section 6: each step with its seconds.
        Some(Event::StartSteps(start)) => ("start_steps", steps_text(start)),
        // CONTRACTS-3.md 5.11: the try, its wait, the status and the error.
        Some(Event::ApiRetry(retry)) => (
            "api_retry",
            format!(
                "{}/{}  in {} s  {}  {}",
                retry.attempt,
                retry.max_retries,
                seconds(retry.retry_delay_ms),
                retry.error_status,
                short(if retry.message.is_empty() { &retry.error } else { &retry.message })
            ),
        ),
        None => ("empty", String::new()),
    };
    format!("{:>6}  {kind:<18}  {text}", event.seq).trim_end().to_string()
}

/// Gives every stored event of a chat to `print`, oldest first. With
/// `follow` it then stays on the stream until the turn that runs ends: by
/// its `turn_completed`, or by the end of the process. A chat with no turn
/// and nothing in its queue has nothing to follow.
pub async fn chat_read(client: &mut Client, chat_id: &str, follow: bool, mut print: impl FnMut(&pb::AgentEvent)) -> Result<(), String> {
    let handle = u32::from(SESSION_HANDLE);
    let stream = StreamName::Session(chat_id.to_string());
    client.subscribe(SESSION_HANDLE, &stream, None).await.map_err(text_of)?;
    // What the stream says first: where its events start, and the chat.
    let mut reset = None;
    // The number of the last event that was printed.
    let mut seq = 0;
    let (mut last, mut waits, mut ended) = (0, false, false);
    while reset.is_none() || seq < last || (follow && waits && !ended) {
        // The engine closes a client that sends nothing for `PING_TIMEOUT`:
        // while a turn is silent, the tool pings each `PING_INTERVAL`.
        let next = match tokio::time::timeout(pitwall_core::limits::PING_INTERVAL, client.next()).await {
            Ok(next) => next,
            Err(_) => {
                client.ping().await.map_err(text_of)?;
                continue;
            }
        };
        let message = match next.map_err(text_of)?.ok_or("the engine closed the connection")? {
            Incoming::Message(pb::HostMessage { body: Some(body) }) => body,
            _ => continue,
        };
        match message {
            FromHost::ResumeReset(first) if first.handle == handle => {
                let Some(pb::resume_reset::State::Session(state)) = first.state else {
                    return Err("the reset of a session stream holds no session".to_string());
                };
                let chat = state.chat.clone().unwrap_or_default();
                // A reset sends the newest turns. The older events are read in pages.
                let mut older = Vec::new();
                let mut before = state.seq + 1;
                while before > seq + 1 {
                    let read = Body::ReadEvents(pb::ReadEvents {
                        chat_id: chat_id.to_string(),
                        before_seq: before,
                    });
                    let list = match run(client, read).await? {
                        Outcome::Events(list) => list,
                        other => return Err(format!("the engine answered {other:?}")),
                    };
                    if list.events.is_empty() {
                        break;
                    }
                    before = list.first_seq;
                    older.splice(0..0, list.events);
                }
                older.iter().filter(|event| event.seq > seq).for_each(&mut print);
                seq = seq.max(state.seq);
                last = chat.last_seq;
                let idle = matches!(chat.state(), pb::SessionState::Idle | pb::SessionState::Exited);
                waits = !idle || chat.queued > 0;
                reset = Some(state);
            }
            // A transient event has the number 0: a part of an answer that
            // streams. It is printed as it comes and moves no number (the
            // contract suites of E63 see the stream through it).
            FromHost::SessionEvent(pb::SessionEvent {
                handle: of,
                event: Some(event),
            }) if of == handle && event.seq == 0 => print(&event),
            FromHost::SessionEvent(pb::SessionEvent {
                handle: of,
                event: Some(event),
            }) if of == handle && event.seq > seq => {
                print(&event);
                seq = event.seq;
                use pb::agent_event::Body as Event;
                ended |= seq > last && matches!(event.body, Some(Event::TurnCompleted(_) | Event::SessionExited(_)));
            }
            FromHost::StreamError(error) if error.handle == handle => return Err(error.error.unwrap_or_default().message),
            _ => {}
        }
    }
    client.unsubscribe(SESSION_HANDLE).await.map_err(text_of)?;
    Ok(())
}

/// The one item whose ID starts with `start`.
pub fn pick<'a, T>(items: &'a [T], id_of: impl Fn(&T) -> &str, start: &str, what: &str) -> Result<&'a T, String> {
    let mut fits = items.iter().filter(|item| id_of(item).starts_with(start));
    match (fits.next(), fits.next()) {
        (Some(one), None) if !start.is_empty() => Ok(one),
        (None, _) => Err(format!("no {what} {start}")),
        _ => Err(format!("more than one {what} starts with {start}")),
    }
}

/// Sends one file to `.context/attachments/` of a workspace, in parts
/// (CONTRACTS-3.md 15.1), and gives the attachment block for a prompt.
pub async fn upload(client: &mut Client, workspace_id: &str, file: &std::path::Path) -> Result<pb::Attachment, String> {
    use pitwall_core::limits::{ATTACHMENT_MAX_BYTES, UPLOAD_CHUNK_MAX_BYTES};
    // The size first: a huge file, a device or a pipe is never read whole.
    let meta = tokio::fs::metadata(file)
        .await
        .map_err(|error| format!("{}: {error}", file.display()))?;
    if !meta.is_file() || meta.len() > ATTACHMENT_MAX_BYTES {
        return Err(format!("{} is not a file of at most {ATTACHMENT_MAX_BYTES} bytes", file.display()));
    }
    let data = tokio::fs::read(file)
        .await
        .map_err(|error| format!("{}: {error}", file.display()))?;
    if data.len() as u64 > ATTACHMENT_MAX_BYTES {
        return Err(format!("{} is larger than {ATTACHMENT_MAX_BYTES} bytes", file.display()));
    }
    let name = file.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
    let extension = file.extension().map(|ext| ext.to_string_lossy().to_lowercase()).unwrap_or_default();
    let media_type = match extension.as_str() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "txt" | "md" | "log" => "text/plain",
        "pdf" => "application/pdf",
        _ => "application/octet-stream",
    };
    let upload_id = pitwall_protocol::ids::new_id();
    let (mut offset, mut stuck) = (0usize, 0);
    loop {
        let end = (offset + UPLOAD_CHUNK_MAX_BYTES).min(data.len());
        let part = Body::UploadAttachment(pb::UploadAttachment {
            workspace_id: workspace_id.to_string(),
            upload_id: upload_id.clone(),
            name: name.clone(),
            media_type: media_type.to_string(),
            total_bytes: data.len() as u64,
            offset: offset as u64,
            data: data[offset..end].to_vec(),
            last: end == data.len(),
        });
        let status = match command(client, part).await? {
            Outcome::Upload(status) => status,
            other => return Err(format!("the engine answered {other:?}")),
        };
        if status.complete {
            return Ok(pb::Attachment {
                path: status.path,
                media_type: media_type.to_string(),
            });
        }
        // The engine says where to go on (15.1 rule 3).
        let next = status.received as usize;
        stuck = if next > offset { 0 } else { stuck + 1 };
        if stuck >= 3 {
            return Err("the engine does not take the parts of this file".to_string());
        }
        offset = next.min(data.len());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A start of `chat` at `started_ms`: each step done with its duration
    /// (`None`: pending), the total, the counts.
    fn a_start(chat: &str, started_ms: u64, durations: [Option<u64>; 6], outcome: &str) -> pb::ChatStart {
        let steps = STEP_IDS
            .iter()
            .zip(durations)
            .map(|(id, duration_ms)| pb::StartStep {
                id: id.to_string(),
                state: match (duration_ms, *id == "mcp" && outcome == "failed") {
                    (None, _) => pb::StartStepState::Pending,
                    (Some(_), true) => pb::StartStepState::Failed,
                    (Some(_), false) => pb::StartStepState::Done,
                } as i32,
                duration_ms,
                ..Default::default()
            })
            .collect();
        pb::ChatStart {
            chat_id: chat.into(),
            outcome: outcome.into(),
            steps: Some(pb::StartSteps {
                started_ms,
                steps,
                done: true,
                total_ms: Some(durations.iter().flatten().sum()),
                mcp_connected: 2,
                mcp_needs_auth: 34,
                mcp_failed: 16,
                ..Default::default()
            }),
            ..Default::default()
        }
    }

    #[test]
    fn e1201_chat_timings_are_oldest_first_with_one_decimal_and_empty_steps() {
        let starts = [
            a_start(
                "c1",
                2_000,
                [Some(100), Some(300), Some(32_100), Some(700), Some(24_800), Some(12_400)],
                "ok",
            ),
            a_start(
                "c1",
                1_000,
                [Some(60), Some(260), Some(1_000), Some(40), Some(5_000), None],
                "failed",
            ),
        ];
        let lines = timings_lines(&starts, |ms| format!("t{ms}"));
        assert_eq!(lines.len(), 3);
        assert!(lines[0].starts_with("start ") && lines[0].ends_with("outcome"), "{}", lines[0]);
        let words = |line: &str| line.split_whitespace().map(str::to_string).collect::<Vec<_>>();
        assert_eq!(
            words(&lines[1]),
            ["t1000", "0.1", "0.3", "1.0", "0.0", "5.0", "6.4", "2", "34", "16", "0", "failed"],
            "the empty first_reply leaves its column empty"
        );
        assert_eq!(
            words(&lines[2]),
            [
                "t2000", "0.1", "0.3", "32.1", "0.7", "24.8", "12.4", "70.4", "2", "34", "16", "0", "ok"
            ]
        );
        // The columns line up: the total is at the same place in each row.
        let end = |line: &str, total: &str| line.find(total).expect("the total") + total.len();
        assert_eq!(end(&lines[1], " 6.4 "), end(&lines[2], " 70.4 "));
    }

    #[test]
    fn e1201_starts_are_slowest_first_with_their_slowest_step() {
        let starts = [
            a_start("fast", 1, [Some(100), Some(300), Some(500), Some(100), Some(600), Some(400)], "ok"),
            a_start(
                "slow",
                2,
                [Some(100), Some(300), Some(32_100), Some(700), Some(24_800), Some(12_400)],
                "ok",
            ),
        ];
        let lines = starts_lines(&starts, |ms| format!("t{ms}"));
        let words = |line: &str| line.split_whitespace().map(str::to_string).collect::<Vec<_>>();
        assert_eq!(words(&lines[1]), ["slow", "t2", "70.4", "hooks", "32.1", "2", "34", "16", "0"]);
        assert_eq!(words(&lines[2])[..5], ["fast", "t1", "2.0", "mcp", "0.6"]);
    }

    #[test]
    fn e1201_chat_read_prints_the_steps_of_a_start() {
        let mut start = a_start("c", 0, [Some(100), Some(300), Some(1_500), Some(40), Some(5_000), None], "failed");
        let mut steps = start.steps.take().expect("steps");
        let event = pb::AgentEvent {
            seq: 7,
            body: Some(pb::agent_event::Body::StartSteps(steps.clone())),
            ..Default::default()
        };
        assert_eq!(
            event_line(&event),
            "     7  start_steps         6.9 s  prepare 0.1 · spawn 0.3 · hooks 1.5 · checkpoint 0.0 · mcp 5.0!  mcp 2/34/16/0"
        );
        steps.done = false;
        steps.steps[4].state = pb::StartStepState::Running as i32;
        steps.steps[4].duration_ms = None;
        let live = pb::AgentEvent {
            body: Some(pb::agent_event::Body::StartSteps(steps)),
            ..Default::default()
        };
        assert!(
            event_line(&live)
                .ends_with("start_steps         running  prepare 0.1 · spawn 0.3 · hooks 1.5 · checkpoint 0.0 · mcp …  mcp 2/34/16/0")
        );
    }

    #[test]
    fn e702_unit_a_host_with_no_range_must_be_updated() {
        let reject = |protocol_max| {
            ClientError::Rejected(pb::Reject {
                code: pb::RejectCode::UpdateRequired as i32,
                message: "the text of the host".to_string(),
                protocol_max,
                ..Default::default()
            })
        };
        assert_eq!(text_of(reject(0)), "Update the host: it runs an older Bastion.");
        assert_eq!(text_of(reject(2)), "the engine refused the connection: the text of the host");
    }

    #[tokio::test]
    async fn e12_the_tool_waits_for_the_token_of_an_engine_that_starts() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path().to_path_buf());
        std::fs::create_dir_all(paths.socket().parent().expect("state")).expect("state");
        // An engine that has its socket and no token yet.
        let _socket = std::os::unix::net::UnixListener::bind(paths.socket()).expect("socket");
        let token = paths.cli_token();
        let writer = tokio::spawn(async move {
            tokio::time::sleep(std::time::Duration::from_millis(300)).await;
            std::fs::write(token, "a-token\n").expect("token");
        });
        // Nobody answers on that socket: the connect must get past the token
        // and wait or fail later, at the handshake.
        let error = match tokio::time::timeout(std::time::Duration::from_secs(2), connect(&paths)).await {
            Ok(Err(error)) => text_of(error),
            Ok(Ok(_)) => panic!("connected to nothing"),
            Err(_) => "the handshake waits: the token was read".to_string(),
        };
        assert!(!error.contains("the token of the tool"), "{error}");
        writer.await.expect("writer");
    }

    #[test]
    fn e37_an_event_is_one_line_with_its_number_its_kind_and_its_text() {
        use pb::agent_event::Body as Event;
        let line = |seq, body| {
            event_line(&pb::AgentEvent {
                seq,
                body: Some(body),
                ..Default::default()
            })
        };
        let said = pb::Item {
            kind: pb::ItemKind::AssistantText as i32,
            text: "ready\nand more".to_string(),
            ..Default::default()
        };
        assert_eq!(
            line(12, Event::ItemCompleted(pb::ItemCompleted { item: Some(said) })),
            "    12  item_completed      assistant_text  ready and more"
        );
        let asked = pb::ApprovalRequested {
            request_id: "r1".to_string(),
            tool_name: "Write".to_string(),
            ..Default::default()
        };
        assert_eq!(line(3, Event::ApprovalRequested(asked)), "     3  approval_requested  r1  Write");
        let done = pb::TurnCompleted {
            status: pb::TurnStatus::Completed as i32,
            ..Default::default()
        };
        assert_eq!(line(40, Event::TurnCompleted(done)), "    40  turn_completed      completed");
        let long = pb::Notice {
            level: pb::NoticeLevel::Error as i32,
            text: "x".repeat(500),
            ..Default::default()
        };
        assert_eq!(line(1, Event::Notice(long)).len(), 28 + 7 + 200);
    }

    fn terminal(id: &str) -> pb::TerminalInfo {
        pb::TerminalInfo {
            terminal_id: id.to_string(),
            ..Default::default()
        }
    }

    #[test]
    fn e11_a_terminal_is_found_by_the_start_of_its_id() {
        let all = [terminal("aa11"), terminal("ab22"), terminal("cc33")];
        assert_eq!(pick_terminal(&all, "c").expect("one fits").terminal_id, "cc33");
        assert_eq!(pick_terminal(&all, "ab22").expect("the full ID").terminal_id, "ab22");
        assert!(pick_terminal(&all, "d").expect_err("none fits").contains("no terminal"));
        let two = pick_terminal(&all, "a").expect_err("two fit");
        assert!(two.contains("aa11") && two.contains("ab22"), "the error names both: {two}");
    }
}
