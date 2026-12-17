//! Card E410 (lead). The outside MCP servers of the host (CONTRACTS-4.md
//! section 6): their processes or connections, their states and retries,
//! their calls, and the six server commands of section 2.
//!
//! - A stdio server (6.2): `command[0]` and its arguments as process
//!   arguments, never a shell line; the environment is `HOME`, `USER`,
//!   `LOGNAME`, `SHELL`, `LANG`, `TMPDIR`, the `PATH` of the login shell, and
//!   each name of `env_names` with its secret; the folder
//!   `<root>/state/mcp/<server_id>/` (mode 0700); stderr to `stderr.log`
//!   there (mode 0600) with each secret replaced by `<secret>`, lines cut at
//!   `AGENT_STDERR_LINE_MAX`, moved to `stderr.log.1` at
//!   `MCP_STDERR_LOG_BYTES`; the stop sequence of an agent.
//! - An HTTP server (6.3): `bastion_net::mcp_http::HttpTransport`, with the
//!   OAuth of `bastion_net::oauth`.
//! - States (6.4): `OFF`, `CONNECTING`, `READY`, `NEEDS_LOGIN`, `FAILED`
//!   with a fixed text of section 18; retry from `FAILED` with `Retry`.
//! - The `PATH` of the login shell (6.2 rule 8) is a lazy item of
//!   `Servers`: computed once, at the first start of a stdio server, with
//!   the `HOME` of `EngineOptions.home`, and kept in memory.
//! - Each change: `self.tool_memory().await?` first; then, in one
//!   `self.store(|s| …)`, the store and the same change in `ToolMemory`
//!   (after a rename, a remove, a reset of `always` rows or a new tool list:
//!   `set_tool_states(s.tool_states()?)` too); then the event; then
//!   `self.tools_changed(..)` for a `tools_changed` event.
//!   The log names a server by its `name`, never its URL, command or
//!   environment.
//!
//! One task runs each enabled server (a "runner"): it connects, keeps the
//! connection, and retries. A new runner of the same server first stops the
//! old one and waits for its end, so two processes of one server never run
//! a handshake at the same time. Each runner has a generation number: only
//! the runner of the current generation writes the state.

use std::collections::{HashMap, HashSet};
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::process::Stdio;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::Duration;

use bastion_agent::hub::CallOutcome;
use bastion_agent::mcp_client::{McpClient, McpClientError, McpTransport, ServerEvent, ServerTool, StdioTransport};
use bastion_agent::tools::assign_hub_names;
use bastion_core::limits::{
    AGENT_KILL_WAIT, AGENT_STDERR_LINE_MAX, AGENT_STOP_WAIT, MCP_COMMAND_ARG_MAX_BYTES, MCP_COMMAND_ARGS_MAX, MCP_ENV_MAX,
    MCP_ENV_NAME_MAX, MCP_HEADER_NAME_MAX, MCP_SECRET_LINE_MIN_BYTES, MCP_SERVER_NAME_MAX, MCP_SERVERS_MAX, MCP_STDERR_LOG_BYTES,
    MCP_URL_MAX_BYTES, OAUTH_REFRESH_EARLY, SECRET_MAX_BYTES,
};
use bastion_core::{EngineError, Secret};
use bastion_net::mcp_http::{HttpError, HttpTransport, HttpWaits, LoginHeader, TokenSource};
use bastion_net::oauth::{self, Discovery, Flows, OAuthClient, OAuthError, Token};
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::McpServerState as State;
use bastion_protocol::pb::host_event::Event;
use bastion_store::{McpServerRow, McpToolRow};
use rustix::process::{Pid, Signal, kill_process_group};
use serde_json::Value;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::sync::watch;
use tokio::task::JoinHandle;

use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, now_ms};
use crate::secrets::SecretStore;

mod header_keys;

/// The MCP version of `initialize` (6.4 rule 1): the `MCP-Protocol-Version` of each later request.
const PROTOCOL_VERSION: &str = "2025-06-18";
/// The text before the `PATH` in the output of the login shell (6.2 rule 8).
const PATH_MARKER: &str = "@@BASTION-PATH@@";
/// The variables of the engine that a stdio server gets (6.2 rule 2).
const PASSED_VARIABLES: &[&str] = &["HOME", "USER", "LOGNAME", "SHELL", "LANG", "TMPDIR"];
/// The header names that `HEADER` may not take (6.1).
const FORBIDDEN_HEADERS: &[&str] = &[
    "host",
    "content-type",
    "content-length",
    "accept",
    "mcp-session-id",
    "mcp-protocol-version",
];
/// What replaces a secret in `stderr.log` (6.2 rule 4).
const HIDDEN: &[u8] = b"<secret>";

// The fixed texts of `McpServer.error` (section 18).
const PROGRAM_DID_NOT_START: &str = "The program did not start.";
const SERVER_STOPPED: &str = "The server stopped.";
const UNREACHABLE: &str = "The server could not be reached.";
const CERTIFICATE: &str = "The certificate of the server is not valid.";
const TIMEOUT: &str = "The server did not answer in time.";
const NOT_MCP: &str = "The server did not speak MCP.";
const REFUSED: &str = "The server refused the login.";
const REDIRECT: &str = "The server answered with a redirect.";
const LOG_IN: &str = "Log in to use this server.";
const LOGIN_EXPIRED: &str = "The login expired. Log in again.";
/// `set_mcp_secret` whose `seen_target` is no longer the server's (7.2).
const SERVER_CHANGED: &str = "This server changed on another device. Check where it points, then enter the secret again.";

/// The running servers of the engine.
pub(crate) struct Servers {
    /// What the engine knows of each server beside its row.
    entries: Mutex<Entries>,
    /// The `PATH` of the login shell, computed at the first start of a stdio server.
    login_path: tokio::sync::OnceCell<String>,
    /// The login flows (8.2), made with the wait of the engine at the first login.
    flows: OnceLock<Flows>,
    /// One list of the snapshot at a time, so an older list never replaces a newer one.
    publishing: Mutex<()>,
    /// One change of what a server trusts at a time (6.1): `upsert_mcp_server`
    /// from its checks to its write (with the secrets that it removes),
    /// `set_mcp_secret` from its read of the row to its write, and
    /// `finish_mcp_login` from its last check of the row to its secrets. So no
    /// write of another connection comes between a check and what it allows.
    trust: Arc<tokio::sync::Mutex<()>>,
}

/// Each server by `server_id`, and the last generation given to a runner,
/// under one lock: a generation is given with the write of its entry.
#[derive(Default)]
struct Entries {
    by_id: HashMap<String, Entry>,
    generation: u64,
}

impl Entries {
    /// The entry of a server, made `OFF` when it is new; its name follows the row.
    fn ensure(&mut self, server_id: &str, name: &str) -> &mut Entry {
        let entry = self.by_id.entry(server_id.to_string()).or_insert_with(|| Entry {
            name: name.to_string(),
            state: State::Off,
            error: String::new(),
            generation: 0,
            client: None,
            stop: None,
            task: None,
        });
        entry.name = name.to_string();
        entry
    }

    /// The entry of a server with the next generation: from now on only a
    /// runner of that generation writes its state.
    fn next(&mut self, server_id: &str) -> Option<&mut Entry> {
        self.generation += 1;
        let generation = self.generation;
        let entry = self.by_id.get_mut(server_id)?;
        entry.generation = generation;
        Some(entry)
    }
}

/// One server: its state, and the runner that holds its connection.
struct Entry {
    name: String,
    state: State,
    error: String,
    generation: u64,
    /// The connection while `READY`.
    client: Option<McpClient>,
    stop: Option<watch::Sender<bool>>,
    task: Option<JoinHandle<()>>,
}

impl Servers {
    pub(crate) fn new() -> Servers {
        Servers {
            entries: Mutex::new(Entries::default()),
            login_path: tokio::sync::OnceCell::new(),
            flows: OnceLock::new(),
            publishing: Mutex::new(()),
            trust: Arc::new(tokio::sync::Mutex::new(())),
        }
    }

    fn entries(&self) -> MutexGuard<'_, Entries> {
        crate::helpers::lock(&self.entries)
    }

    /// Tells the runner of a server to stop, and takes its right to write the
    /// state; its task stays, so the next runner waits for its end.
    fn signal_stop(&self, server_id: &str) {
        if let Some(stop) = self.entries().next(server_id).and_then(|entry| entry.stop.take()) {
            let _ = stop.send(true);
        }
    }

    /// Ends the runner of a server: a new generation, the stop sign, and the
    /// handle of the old task (its end is the end of its process).
    fn halt(&self, server_id: &str, state: State) -> Option<JoinHandle<()>> {
        let mut entries = self.entries();
        let entry = entries.next(server_id)?;
        entry.state = state;
        entry.error.clear();
        entry.client = None;
        if let Some(stop) = entry.stop.take() {
            let _ = stop.send(true);
        }
        entry.task.take()
    }
}

/// The waits before a server is connected again (6.4 rule 4): `first`, then
/// doubled up to `max`. The engine passes `MCP_RETRY_FIRST` and
/// `MCP_RETRY_MAX`; a test passes milliseconds.
pub struct Retry {
    first: Duration,
    max: Duration,
    upcoming: Duration,
    _private: (),
}

impl Retry {
    pub fn new(first: Duration, max: Duration) -> Retry {
        Retry {
            first,
            max,
            upcoming: first,
            _private: (),
        }
    }

    /// The next wait: `first`, then each time twice the last, at most `max`.
    // The contract names it `next` (CONTRACTS-4.md 21.2); it never ends, so it is no iterator.
    #[allow(clippy::should_implement_trait)]
    pub fn next(&mut self) -> Duration {
        let wait = self.upcoming.min(self.max);
        self.upcoming = wait.saturating_mul(2).min(self.max);
        wait
    }

    /// `READY` sets the wait back to `first`.
    pub fn reset(&mut self) {
        self.upcoming = self.first;
    }
}

/// Why a connection did not become `READY`, and whether it is tried again.
struct Failure {
    state: State,
    error: String,
    retry: bool,
}

impl Failure {
    fn failed(error: &str) -> Failure {
        Failure {
            state: State::Failed,
            error: error.to_string(),
            retry: true,
        }
    }

    /// No retry until `set_mcp_secret`, `finish_mcp_login` or `reconnect_mcp_server` (6.4 rule 4).
    fn waits_for_owner(state: State, error: &str) -> Failure {
        Failure {
            state,
            error: error.to_string(),
            retry: false,
        }
    }
}

/// The stored names of the transports and the auths (4.2 rule 1), the
/// first one also for a value that `check_server` lets through no more.
const TRANSPORTS: [(pb::McpTransport, &str); 2] = [(pb::McpTransport::Stdio, "stdio"), (pb::McpTransport::Http, "http")];
const AUTHS: [(pb::McpAuth, &str); 3] = [
    (pb::McpAuth::None, "none"),
    (pb::McpAuth::Header, "header"),
    (pb::McpAuth::Oauth, "oauth"),
];

/// The stored name of a value of `table`.
fn name_in<T: PartialEq>(table: &[(T, &'static str)], value: T) -> &'static str {
    table.iter().find(|(known, _)| *known == value).unwrap_or(&table[0]).1
}

/// The value of a stored name; `UNSPECIFIED` for another name.
fn value_in<T: Copy + Default>(table: &[(T, &str)], name: &str) -> T {
    table
        .iter()
        .find(|(_, known)| *known == name)
        .map_or_else(T::default, |(value, _)| *value)
}

fn transport_of(name: &str) -> pb::McpTransport {
    value_in(&TRANSPORTS, name)
}

fn auth_of(name: &str) -> pb::McpAuth {
    value_in(&AUTHS, name)
}

/// A server with an OAuth login (8.1).
fn takes_oauth(row: &McpServerRow) -> bool {
    (transport_of(&row.transport), auth_of(&row.auth)) == (pb::McpTransport::Http, pb::McpAuth::Oauth)
}

/// The parts of a URL that 6.1 looks at.
#[derive(Debug, PartialEq)]
struct UrlParts {
    /// Scheme, host and port, in lower case, the port always written.
    origin: String,
    /// The path and the query.
    rest: String,
}

/// The URL rule of 6.1: at most `MCP_URL_MAX_BYTES`; `https`, or `http` on
/// `127.0.0.1`, `[::1]` or `localhost`; no user part; no fragment.
fn url_parts(url: &str) -> Option<UrlParts> {
    if url.len() > MCP_URL_MAX_BYTES || url.contains('#') || url.chars().any(|c| c.is_control() || c == ' ') {
        return None;
    }
    let (scheme, after) = url.split_once("://")?;
    let scheme = scheme.to_ascii_lowercase();
    let end = after.find(['/', '?']).unwrap_or(after.len());
    let (authority, rest) = after.split_at(end);
    if authority.is_empty() || authority.contains('@') {
        return None;
    }
    let (host, port) = if let Some(inner) = authority.strip_prefix('[') {
        let (host, tail) = inner.split_once(']')?;
        (format!("[{host}]"), tail.strip_prefix(':'))
    } else {
        match authority.rsplit_once(':') {
            Some((host, port)) => (host.to_string(), Some(port)),
            None => (authority.to_string(), None),
        }
    };
    let host = host.to_ascii_lowercase();
    if host.is_empty() || host == "[]" {
        return None;
    }
    let port: u16 = match port {
        Some(port) => port.parse().ok()?,
        None if scheme == "https" => 443,
        None => 80,
    };
    let loopback = matches!(host.as_str(), "127.0.0.1" | "[::1]" | "localhost");
    if !(scheme == "https" || (scheme == "http" && loopback)) {
        return None;
    }
    Some(UrlParts {
        origin: format!("{scheme}://{host}:{port}"),
        rest: rest.to_string(),
    })
}

/// A character of the token set of HTTP (RFC 9110 section 5.6.2).
fn is_token_char(c: char) -> bool {
    c.is_ascii_alphanumeric() || "!#$%&'*+-.^_`|~".contains(c)
}

/// The checks of the table of 6.1, else `INVALID_ARGUMENT`.
pub(crate) fn check_server(server: &pb::McpServer) -> Result<(pb::McpTransport, pb::McpAuth), EngineError> {
    let invalid = |what: &str| Err(EngineError::invalid(what.to_string()));
    if !is_valid_id(&server.server_id) {
        return invalid("the ID of a server is a UUID v4 in lower case");
    }
    let name = &server.name;
    let name_ok = name.chars().count() <= MCP_SERVER_NAME_MAX
        && name.chars().next().is_some_and(|c| c.is_ascii_lowercase())
        && name.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-');
    if !name_ok {
        return invalid(&format!(
            "the name of a server is 1 to {MCP_SERVER_NAME_MAX} characters of a-z, 0-9 and -, the first a letter"
        ));
    }
    if name == "bastion" {
        return invalid("bastion is the name of the hub");
    }
    let transport = pb::McpTransport::try_from(server.transport).unwrap_or(pb::McpTransport::Unspecified);
    let auth = pb::McpAuth::try_from(server.auth).unwrap_or(pb::McpAuth::Unspecified);
    match transport {
        pb::McpTransport::Stdio => {
            let command_ok = !server.command.is_empty()
                && server.command.len() <= MCP_COMMAND_ARGS_MAX
                && server
                    .command
                    .iter()
                    .all(|arg| !arg.is_empty() && arg.len() <= MCP_COMMAND_ARG_MAX_BYTES && !arg.contains('\0'));
            if !command_ok {
                return invalid(&format!(
                    "the command is 1 to {MCP_COMMAND_ARGS_MAX} texts of 1 to {MCP_COMMAND_ARG_MAX_BYTES} bytes, with no NUL"
                ));
            }
            if server.env_names.len() > MCP_ENV_MAX {
                return invalid(&format!("at most {MCP_ENV_MAX} environment names"));
            }
            let mut seen = HashSet::new();
            for env in &server.env_names {
                let env_ok = env.len() <= MCP_ENV_NAME_MAX
                    && env.chars().next().is_some_and(|c| !c.is_ascii_digit())
                    && env.chars().all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_');
                if !env_ok || !seen.insert(env) {
                    return invalid(&format!(
                        "an environment name is 1 to {MCP_ENV_NAME_MAX} characters of A-Z, 0-9 and _, the first not a digit, each once"
                    ));
                }
            }
            if !server.url.is_empty() || auth != pb::McpAuth::None || !server.header_name.is_empty() {
                return invalid("a stdio server has no URL, no login and no header");
            }
        }
        pb::McpTransport::Http => {
            if !server.command.is_empty() || !server.env_names.is_empty() {
                return invalid("an HTTP server has no command and no environment");
            }
            if url_parts(&server.url).is_none() {
                return invalid(&format!(
                    "the URL is https, or http on 127.0.0.1, [::1] or localhost, at most {MCP_URL_MAX_BYTES} bytes, with no user and no fragment"
                ));
            }
            match auth {
                pb::McpAuth::Header => {
                    let header = &server.header_name;
                    let header_ok = !header.is_empty()
                        && header.chars().count() <= MCP_HEADER_NAME_MAX
                        && header.chars().all(is_token_char)
                        && !FORBIDDEN_HEADERS.contains(&header.to_ascii_lowercase().as_str());
                    if !header_ok {
                        return invalid(&format!(
                            "the header name is 1 to {MCP_HEADER_NAME_MAX} characters of the token set, not one that the transport sets"
                        ));
                    }
                }
                pb::McpAuth::None | pb::McpAuth::Oauth => {
                    if !server.header_name.is_empty() {
                        return invalid("only HEADER has a header name");
                    }
                }
                pb::McpAuth::Unspecified => return invalid("the login of an HTTP server is NONE, HEADER or OAUTH"),
            }
        }
        pb::McpTransport::Unspecified => return invalid("the transport is STDIO or HTTP"),
    }
    Ok((transport, auth))
}

/// True when a change of the row needs a new connection (6.1: a change of
/// only `name`, or `enabled` true to true, does not connect again).
fn connection_changed(old: &McpServerRow, new: &McpServerRow) -> bool {
    old.command != new.command
        || old.env_names != new.env_names
        || old.url != new.url
        || old.auth != new.auth
        || old.header_name != new.header_name
}

/// The slots that a change of the row removes (6.1), and whether the
/// `always` rows of the server go back to `on`.
fn lost_trust(old: &McpServerRow, new: &McpServerRow, slots: &[String]) -> (Vec<String>, bool) {
    let mut lost = Vec::new();
    let mut reset_always = false;
    let old_url = url_parts(&old.url);
    let new_url = url_parts(&new.url);
    let new_origin = old_url.as_ref().map(|u| &u.origin) != new_url.as_ref().map(|u| &u.origin);
    let transport = transport_of(&old.transport);
    if transport == pb::McpTransport::Http {
        if new_origin {
            reset_always = true;
        }
        if new_origin || old.auth != new.auth {
            lost.extend(["oauth", "oauth-client", "header"].map(String::from));
        } else if old_url != new_url {
            lost.extend(["oauth", "oauth-client"].map(String::from));
        }
    }
    let new_program = old.command.first() != new.command.first();
    if transport == pb::McpTransport::Stdio && new_program {
        reset_always = true;
    }
    for slot in slots {
        if let Some(env) = slot.strip_prefix("env:")
            && (new_program || !new.env_names.iter().any(|name| name == env))
        {
            lost.push(slot.clone());
        }
    }
    lost.retain(|slot| slots.contains(slot));
    lost.dedup();
    (lost, reset_always)
}

impl Engine {
    /// `upsert_mcp_server` (6.1): the checks of the table of 6.1
    /// (`INVALID_ARGUMENT`), `ALREADY_EXISTS` for the name of another server,
    /// `LIMIT_EXCEEDED` above `MCP_SERVERS_MAX`, `FAILED_PRECONDITION` for a
    /// change of `transport`. A server that points elsewhere loses its
    /// secrets and its `always` rows (6.1). Answers at once with the state
    /// `CONNECTING` (or `OFF`); the connection runs after the answer.
    pub(crate) async fn upsert_mcp_server(&self, upsert: pb::UpsertMcpServer) -> Result<pb::McpServer, EngineError> {
        self.upsert_mcp_server_checked(upsert, |_, _| Ok(())).await
    }

    /// A reviewed copy checks the same source and conflicts under the store lock at insertion.
    pub(crate) async fn upsert_mcp_server_checked(
        &self,
        upsert: pb::UpsertMcpServer,
        verify: impl Fn(&bastion_store::Store, &[McpServerRow]) -> Result<(), EngineError> + Send + 'static,
    ) -> Result<pb::McpServer, EngineError> {
        let server = upsert.server.ok_or_else(|| EngineError::invalid("a server"))?;
        let (transport, auth) = check_server(&server)?;
        // The checks against the other rows; the old row of this server.
        let candidate = server.clone();
        let checked = move |store: &bastion_store::Store| -> Result<Option<McpServerRow>, EngineError> {
            let server = &candidate;
            let all = store.mcp_servers()?;
            verify(store, &all)?;
            let existing = all.iter().find(|row| row.server_id == server.server_id).cloned();
            if all.iter().any(|row| row.name == server.name && row.server_id != server.server_id) {
                return Err(EngineError::new(
                    ErrorCode::AlreadyExists,
                    format!("another server is named {}", server.name),
                ));
            }
            if let Some(old) = &existing
                && transport_of(&old.transport) != transport
            {
                return Err(EngineError::new(
                    ErrorCode::FailedPrecondition,
                    "the transport of a server never changes: remove the server and add it again",
                ));
            }
            if existing.is_none() && all.len() >= MCP_SERVERS_MAX {
                return Err(EngineError::new(
                    ErrorCode::LimitExceeded,
                    format!("at most {MCP_SERVERS_MAX} servers on a host"),
                ));
            }
            Ok(existing)
        };
        // Until the row is written: a check that passes here still holds at
        // the write, so no secret is removed for a write that is then refused.
        let trust = self.inner.servers.trust.clone().lock_owned().await;
        let (existing, checked) = self
            .store_blocking(move |engine| {
                let existing = engine.store(|store| Ok(checked(store)))??;
                Ok((existing, checked))
            })
            .await?;
        let row = McpServerRow {
            server_id: server.server_id.clone(),
            name: server.name.clone(),
            transport: name_in(&TRANSPORTS, transport).to_string(),
            command: server.command.clone(),
            env_names: server.env_names.clone(),
            url: server.url.clone(),
            auth: name_in(&AUTHS, auth).to_string(),
            header_name: server.header_name.clone(),
            enabled: server.enabled,
            oauth_issuer: existing.as_ref().map(|old| old.oauth_issuer.clone()).unwrap_or_default(),
            oauth_redirect_uri: existing.as_ref().map(|old| old.oauth_redirect_uri.clone()).unwrap_or_default(),
            created_ms: existing.as_ref().map_or_else(now_ms, |old| old.created_ms),
        };
        let secrets = self.secrets().await?;
        let (mut lost, reset_always) = match &existing {
            Some(old) => lost_trust(old, &row, &secrets.slots(&row.server_id)),
            None => (Vec::new(), false),
        };
        if existing
            .as_ref()
            .is_some_and(|old| old.url != row.url || old.header_name != row.header_name)
            && !lost.iter().any(|slot| slot == "header")
            && secrets
                .get(&row.server_id, "header")
                .await?
                .as_ref()
                .is_some_and(header_keys::enrolled)
        {
            lost.push("header".into());
        }
        let renamed = existing.as_ref().is_some_and(|old| old.name != row.name);
        let switched = existing.as_ref().is_some_and(|old| old.enabled != row.enabled);

        // A runner that reads the new row must never read the old secrets
        // (a header for the old site): it is told to stop before the write.
        let connect = row.enabled && existing.as_ref().is_none_or(|old| !old.enabled || connection_changed(old, &row));
        if connect || !row.enabled {
            self.inner.servers.signal_stop(&row.server_id);
        }
        let memory = self.tool_memory().await?;
        // A token or a header value is for one site, an `env:` value for one
        // program (6.1). They go before the new row is written, so nothing
        // reads the new row with them.
        for slot in &lost {
            if let Err(error) = secrets.remove(&row.server_id, slot).await {
                if slot == "header" {
                    // A change of target is only safe after retiring the old credentials.
                    if let Some(old) = existing.as_ref().filter(|old| old.enabled && (connect || !row.enabled)) {
                        self.launch(old, memory);
                    }
                    return Err(error.into());
                }
                tracing::error!(%error, server = %row.name, slot = %slot, "a secret of a server that points elsewhere was not removed");
            }
        }
        // Keep the trust lock with the write even if the caller drops its
        // future while the blocking thread waits for the store.
        let to_write = row.clone();
        let (written, trust) = self
            .store_blocking(move |engine| {
                let row = to_write;
                let memory = engine
                    .inner
                    .tool_memory
                    .get()
                    .ok_or_else(|| EngineError::internal("the server update", "tool memory is missing"))?;
                let written = engine.store(|s| {
                    // Another connection may have written since the first checks:
                    // they run again with the write.
                    if let Err(error) = checked(s) {
                        return Ok(Err(error));
                    }
                    let reset = s.upsert_mcp_server(&row, reset_always, now_ms())?;
                    memory.set_server(row.clone());
                    if renamed || reset_always {
                        let tools = s.mcp_tools()?.into_iter().filter(|t| t.server_id == row.server_id).collect();
                        memory.set_tools(&row.server_id, tools);
                        memory.set_tool_states(s.tool_states()?);
                    }
                    Ok(Ok(reset))
                });
                Ok((written, trust))
            })
            .await?;
        let reset = match written.and_then(|written| written) {
            Ok(reset) => reset,
            Err(error) => {
                // The old row stays: its runner, stopped above, starts again.
                if let Some(old) = existing.as_ref().filter(|old| old.enabled && (connect || !row.enabled)) {
                    self.launch(old, memory);
                }
                return Err(error);
            }
        };
        drop(trust);

        self.inner.servers.entries().ensure(&row.server_id, &row.name);
        if !row.enabled {
            // The old runner stops its process by itself; nobody waits for it.
            drop(self.inner.servers.halt(&row.server_id, State::Off));
            memory.set_server_state(&row.server_id, State::Off);
        } else if connect {
            self.launch(&row, memory);
        }
        let made = self.publish_server(&row.server_id, true).await?;
        // A new name or a switch changes the hub names that a chat gets (10.6).
        let organizations = if renamed || switched { self.organization_ids()? } else { reset };
        self.announce_tools(&organizations);
        Ok(made)
    }

    /// `remove_mcp_server`: stops it, removes its row, its tools, its keys,
    /// its secrets and its folder. `NOT_FOUND`.
    pub(crate) async fn remove_mcp_server(&self, server_id: &str) -> Result<(), EngineError> {
        let row = self.server_row(server_id)?;
        let memory = self.tool_memory().await?;
        // From the stop of the runner to the removal of the secrets: a
        // `set_mcp_secret` comes whole before (its secret is removed, the
        // runner it started is stopped) or after (no row), never leaving a
        // secret that a new server with the same ID would get, nor a
        // process of a deleted server.
        let trust = self.inner.servers.trust.lock().await;
        if let Some(task) = self.inner.servers.halt(server_id, State::Off) {
            end_runner(task, &row.name, runner_deadline()).await;
        }
        self.store(|s| {
            s.remove_mcp_server(server_id)?;
            memory.remove_server(server_id);
            memory.set_tool_states(s.tool_states()?);
            Ok(())
        })?;
        self.inner.servers.entries().by_id.remove(server_id);
        match self.secrets().await {
            Ok(secrets) => {
                if let Err(error) = secrets.remove_server(server_id).await {
                    tracing::error!(%error, server = %row.name, "the secrets of a removed server were not removed");
                }
            }
            Err(error) => tracing::error!(%error, server = %row.name, "the secrets of a removed server were not removed"),
        }
        drop(trust);
        let folder = self.server_folder(server_id);
        match tokio::fs::remove_dir_all(&folder).await {
            Ok(()) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => tracing::warn!(%error, server = %row.name, "the folder of a removed server was not removed"),
        }
        {
            // The list is made under the lock: a state published meanwhile is in it.
            let _one = crate::helpers::lock(&self.inner.servers.publishing);
            let list = self.server_list(self.inner.secrets.get())?;
            self.registry().publish(|snapshot| {
                snapshot.mcp_servers = list;
                Some(Event::McpServerRemoved(pb::Removed { id: server_id.to_string() }))
            });
        }
        self.announce_tools(&self.organization_ids()?);
        Ok(())
    }

    /// `set_mcp_secret` (7.2): a slot that 7.2 does not allow for this
    /// server, a value above `SECRET_MAX_BYTES` or with a NUL:
    /// `INVALID_ARGUMENT`. An empty value removes the slot. A running server
    /// connects again.
    pub(crate) async fn set_mcp_secret(&self, set: pb::SetMcpSecret) -> Result<(), EngineError> {
        // From the read of the row to the write: an upsert that points the
        // server elsewhere comes whole before or after, so no header of the
        // old site and no `env:` value of the old program is kept for it.
        let trust = self.inner.servers.trust.lock().await;
        let row = self.server_row(&set.server_id)?;
        let slot = set.slot.as_str();
        let allowed = match (transport_of(&row.transport), auth_of(&row.auth)) {
            (pb::McpTransport::Stdio, _) => slot
                .strip_prefix("env:")
                .is_some_and(|env| row.env_names.iter().any(|name| name == env)),
            (pb::McpTransport::Http, pb::McpAuth::Header) => slot == "header",
            // The engine writes the token; the owner can only log out (7.2).
            (pb::McpTransport::Http, pb::McpAuth::Oauth) => slot == "oauth" && set.value.is_empty(),
            _ => false,
        };
        if !allowed {
            return Err(EngineError::invalid(format!("the slot {slot} is not one that this server takes")));
        }
        if set.value.len() > SECRET_MAX_BYTES {
            return Err(EngineError::invalid(format!("a secret is at most {SECRET_MAX_BYTES} bytes")));
        }
        if set.value.contains('\0') {
            return Err(EngineError::invalid("a secret holds no NUL"));
        }
        // Where the client saw the secret going, checked on the row of now.
        let target = match slot.strip_prefix("env:") {
            Some(_) => row.command.first().map_or("", String::as_str),
            None => row.url.as_str(),
        };
        if !set.seen_target.is_empty() && set.seen_target != target {
            return Err(EngineError::new(ErrorCode::FailedPrecondition, SERVER_CHANGED));
        }
        let secrets = self.secrets().await?;
        if slot == "header" {
            let (revision, current) = secrets.header_snapshot(&row.server_id)?;
            if current.as_ref().is_some_and(header_keys::enrolled) {
                return Err(EngineError::new(
                    ErrorCode::FailedPrecondition,
                    "Use Manage header keys to edit this list.",
                ));
            }
            let value = (!set.value.is_empty()).then(|| Secret::new(set.value));
            if secrets.replace_header(&row.server_id, &revision, value).await?.is_none() {
                return Err(EngineError::new(ErrorCode::FailedPrecondition, SERVER_CHANGED));
            }
        } else if set.value.is_empty() {
            secrets.remove(&row.server_id, slot).await?;
        } else {
            secrets.put(&row.server_id, slot, &Secret::new(set.value)).await?;
        }
        // Under `trust` too: a remove waits for it, then stops this runner.
        if row.enabled {
            self.launch(&row, self.tool_memory().await?);
        }
        drop(trust);
        self.publish_server(&row.server_id, true).await?;
        Ok(())
    }

    /// `begin_mcp_login` (8.1, 8.2): discovery, registration when needed (the
    /// new client kept in the flow only), and the flow.
    pub(crate) async fn begin_mcp_login(&self, begin: pb::BeginMcpLogin) -> Result<pb::McpLogin, EngineError> {
        let row = self.server_row(&begin.server_id)?;
        if !takes_oauth(&row) {
            return Err(EngineError::new(ErrorCode::FailedPrecondition, "this server has no OAuth login"));
        }
        if begin.redirect_port == 0 || begin.redirect_port > u32::from(u16::MAX) {
            return Err(EngineError::invalid("the redirect port is 1 to 65535"));
        }
        let waits = self.oauth_waits();
        let tool_failed = |error: OAuthError| EngineError::new(ErrorCode::ToolFailed, error.to_string());
        let discovery = oauth::discover(&row.url, waits).await.map_err(|error| {
            // Only the fixed text: the `Debug` and the cause of an OAuth error
            // can hold a URL, which the log never gets (section 15).
            tracing::warn!(%error, server = %row.name, "the login data of a server was not found");
            tool_failed(error)
        })?;
        let redirect_uri = format!("http://127.0.0.1:{}/callback", begin.redirect_port);
        let stored = match self.secrets().await?.get(&row.server_id, "oauth-client").await? {
            Some(value) => OAuthClient::from_secret(&value).ok(),
            None => None,
        };
        let known = row.oauth_issuer == discovery.issuer && row.oauth_redirect_uri == redirect_uri;
        let (client, new_client) = match stored {
            Some(client) if known => (client, false),
            _ => (oauth::register(&discovery, &redirect_uri, waits).await.map_err(tool_failed)?, true),
        };
        Ok(self
            .flows()
            .begin(&row.server_id, discovery, client, new_client, &redirect_uri, now_ms()))
    }

    /// `finish_mcp_login` (8.3): the token into `oauth`, a new client into
    /// `oauth-client` and the two columns (store row, then secrets), then the
    /// server connects.
    pub(crate) async fn finish_mcp_login(&self, finish: pb::FinishMcpLogin) -> Result<pb::McpServer, EngineError> {
        let row = self.server_row(&finish.server_id)?;
        let secrets = self.secrets().await?;
        if secrets.is_corrupt() {
            return Err(crate::secrets::SecretError::Corrupt.into());
        }
        let flow = self
            .flows()
            .take(&row.server_id, &finish.flow_id, &finish.state, now_ms())
            .map_err(|error| match error {
                OAuthError::StateMismatch => EngineError::invalid(error.to_string()),
                other => EngineError::not_found(other.to_string()),
            })?;
        // A token is for one site (6.1): a flow that began before the URL or
        // the login of the server changed is not one of this server now.
        let of_this_site = |row: &McpServerRow| {
            let resource = &row.url[..row.url.find(['?', '#']).unwrap_or(row.url.len())];
            takes_oauth(row) && flow.discovery.resource == resource
        };
        if !of_this_site(&row) {
            tracing::info!(server = %row.name, "a login that began before the server changed is refused");
            return Err(EngineError::not_found(OAuthError::FlowNotFound.to_string()));
        }
        if !finish.error.is_empty() {
            tracing::info!(server = %row.name, error = %finish.error, "the login page refused a login");
            return Err(EngineError::new(ErrorCode::ToolFailed, OAuthError::Refused.to_string()));
        }
        let token = oauth::exchange(&flow, &finish.code, now_ms(), self.oauth_waits())
            .await
            .map_err(|error| EngineError::new(ErrorCode::ToolFailed, error.to_string()))?;
        let memory = self.tool_memory().await?;
        // The server can change while the code is exchanged, which takes a
        // while: the same check again on the row of now, with no upsert
        // between it and the writes.
        let trust = self.inner.servers.trust.lock().await;
        let row = self.server_row(&finish.server_id)?;
        if !of_this_site(&row) {
            tracing::info!(server = %row.name, "a login whose server changed during its exchange is refused");
            return Err(EngineError::not_found(OAuthError::FlowNotFound.to_string()));
        }
        if flow.new_client {
            let issuer = flow.discovery.issuer.clone();
            let redirect_uri = flow.redirect_uri.clone();
            self.store(|s| {
                s.set_oauth_client(&row.server_id, &issuer, &redirect_uri)?;
                if let Some(updated) = s.mcp_server(&row.server_id)? {
                    memory.set_server(updated);
                }
                Ok(())
            })?;
            secrets.put(&row.server_id, "oauth-client", &flow.client.to_secret()).await?;
        }
        secrets.put(&row.server_id, "oauth", &token.to_secret()).await?;
        drop(trust);
        if row.enabled {
            self.launch(&row, memory);
        }
        self.publish_server(&row.server_id, true).await
    }

    /// `reconnect_mcp_server`: connects at once. `FAILED_PRECONDITION` for a
    /// server that is off.
    pub(crate) async fn reconnect_mcp_server(&self, server_id: &str) -> Result<pb::McpServer, EngineError> {
        let row = self.server_row(server_id)?;
        if !row.enabled {
            return Err(EngineError::new(ErrorCode::FailedPrecondition, "this server is off"));
        }
        self.launch(&row, self.tool_memory().await?);
        self.publish_server(&row.server_id, true).await
    }

    /// Connects each enabled server, beside the rest (6.4 rule 6). After
    /// `stop_agents` it starts nothing (`launch` checks).
    pub(crate) fn start_mcp_servers(&self) {
        let engine = self.clone();
        tokio::spawn(async move {
            let started = async {
                let memory = engine.tool_memory().await?;
                for row in engine.store(|s| s.mcp_servers())? {
                    if row.enabled {
                        engine.launch(&row, memory);
                    } else {
                        engine.inner.servers.entries().ensure(&row.server_id, &row.name);
                    }
                }
                Ok::<(), EngineError>(())
            };
            if let Err(error) = started.await {
                tracing::error!(%error, "the outside servers were not started");
            }
        });
    }

    /// Stops every server (6.2 rule 7, 6.3 rule 3), before the agents stop.
    pub(crate) async fn stop_mcp_servers(&self) {
        let names: Vec<(String, String)> = self
            .inner
            .servers
            .entries()
            .by_id
            .iter()
            .map(|(id, entry)| (id.clone(), entry.name.clone()))
            .collect();
        let tasks: Vec<(JoinHandle<()>, String)> = names
            .into_iter()
            .filter_map(|(id, name)| self.inner.servers.halt(&id, State::Off).map(|task| (task, name)))
            .collect();
        // The runners stop side by side: one deadline for all of them.
        let deadline = runner_deadline();
        for (task, name) in tasks {
            end_runner(task, &name, deadline).await;
        }
    }

    /// One call of an outside tool (6.5), after the question. A server that
    /// is not `READY` gets no call: the text of 6.5 rule 2 (the hub offers
    /// its tools anyway, 10.4 rule 3). `None`: the call ended by one of the
    /// ways of 5.3 (`guard.ended()`); dropping the call of `McpClient` sends
    /// `notifications/cancelled` to the server.
    pub(crate) async fn call_outside_tool(&self, server: &str, tool: &str, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let not_connected = || CallOutcome::Text {
            text: format!("The server {server} is not connected now."),
            is_error: true,
        };
        let client = {
            let entries = self.inner.servers.entries();
            entries
                .by_id
                .values()
                .find(|entry| entry.name == server && entry.state == State::Ready)
                .and_then(|entry| entry.client.clone())
        };
        let Some(client) = client else {
            tracing::info!(chat = %guard.chat_id(), server, tool, "a call of a server that is not connected");
            return Some(not_connected());
        };
        let arguments = if arguments.is_null() {
            Value::Object(Default::default())
        } else {
            arguments
        };
        let wait = self.inner.waits.mcp_call;
        let started = std::time::Instant::now();
        let Some(answer) = unless_ended(guard.ended(), client.call(tool, arguments, wait)).await else {
            tracing::info!(chat = %guard.chat_id(), server, tool, "a call of an outside tool ended before its answer");
            return None;
        };
        let (outcome, said) = match answer {
            Ok(Ok(result)) => (CallOutcome::Result(result), "answered"),
            Ok(Err((code, message))) => (
                CallOutcome::ServerError {
                    server: server.to_string(),
                    code,
                    message,
                },
                "answered with an error",
            ),
            Err(McpClientError::Timeout) => (
                CallOutcome::Text {
                    text: format!("The server {server} did not answer in {} seconds.", wait.as_secs()),
                    is_error: true,
                },
                "timed out",
            ),
            Err(_) => (not_connected(), "lost its connection"),
        };
        tracing::info!(chat = %guard.chat_id(), server, tool, ms = started.elapsed().as_millis() as u64, outcome = said, "a call of an outside tool");
        Some(outcome)
    }

    /// The servers for `HostSnapshot.mcp_servers`, by name.
    pub(crate) fn mcp_server_snapshot(&self) -> Vec<pb::McpServer> {
        self.server_list(self.inner.secrets.get()).unwrap_or_else(|error| {
            tracing::error!(%error, "the servers of the snapshot were not read");
            Vec::new()
        })
    }

    /// At the start, once the protected store is open (21.4): the snapshot
    /// was made before it, with no `secrets_set`. Each server is published
    /// again, and one whose slots were missing gets its `mcp_server_upserted`
    /// (section 2), so a client that subscribed in between learns them.
    pub(crate) async fn publish_servers_with_slots(&self) {
        let rows = match self.store(|s| s.mcp_servers()) {
            Ok(rows) => rows,
            Err(error) => return tracing::error!(%error, "the servers were not read for their slots"),
        };
        for row in rows {
            if let Err(error) = self.publish_server(&row.server_id, false).await {
                tracing::warn!(%error, server = %row.name, "a server was not published with its slots");
            }
        }
    }
}

/// Waits for the end of a runner that was told to stop: at most the close of
/// its client and the stop sequence of its process. A runner that is still
/// there then is aborted; its process is killed with it (`Process` on drop).
async fn end_runner(task: JoinHandle<()>, name: &str, deadline: tokio::time::Instant) {
    let abort = task.abort_handle();
    match tokio::time::timeout_at(deadline, task).await {
        Ok(Ok(())) => {}
        Ok(Err(error)) => tracing::warn!(%error, server = %name, "the runner of a server ended badly"),
        Err(_) => {
            tracing::warn!(server = %name, "the runner of a server did not end in time; it is aborted");
            abort.abort();
        }
    }
}

/// `work`, unless `ended` comes first. `ended` is looked at first at each
/// poll, so a call that ended never sends `tools/call` to the server (5.3).
async fn unless_ended<T>(ended: impl Future<Output = ()>, work: impl Future<Output = T>) -> Option<T> {
    tokio::select! {
        biased;
        () = ended => None,
        done = work => Some(done),
    }
}

/// When a runner told to stop now has ended at the latest.
fn runner_deadline() -> tokio::time::Instant {
    tokio::time::Instant::now() + AGENT_STOP_WAIT * 2 + AGENT_KILL_WAIT
}

/// Ends when the runner is told to stop, or when its sender is gone.
async fn stopped(stop: &mut watch::Receiver<bool>) {
    while !*stop.borrow() {
        if stop.changed().await.is_err() {
            return;
        }
    }
}

/// A connection that got to `READY`.
struct Link {
    client: McpClient,
    tools: Vec<ServerTool>,
    events: tokio::sync::mpsc::Receiver<ServerEvent>,
    /// A stdio server.
    process: Option<Process>,
    /// An HTTP server: what its transport and its login said last.
    seen: Option<Arc<Seen>>,
}

impl Link {
    /// Why the connection ended by itself.
    fn failure(&self) -> Failure {
        match &self.seen {
            Some(seen) => http_failure(seen, &McpClientError::Closed),
            None => Failure::failed(SERVER_STOPPED),
        }
    }

    /// Closes the connection and stops the process (6.2 rule 7). The close
    /// of the client waits at most `AGENT_STOP_WAIT`: a server that reads
    /// nothing must not keep its process from the stop sequence.
    async fn close(self) {
        if tokio::time::timeout(AGENT_STOP_WAIT, self.client.close()).await.is_err() {
            tracing::warn!("the connection of a server did not close in time; its process is stopped");
        }
        if let Some(process) = self.process {
            process.stop().await;
        }
    }
}

/// The process of a stdio server, the leader of its own group.
struct Process {
    child: tokio::process::Child,
    group: Option<Pid>,
}

impl Process {
    /// The stop sequence of an agent (CONTRACTS-3.md 6.2): stdin is closed by
    /// the end of the client, then `AGENT_STOP_WAIT`, `SIGTERM` to the group,
    /// `AGENT_KILL_WAIT`, `SIGKILL`.
    async fn stop(mut self) {
        if tokio::time::timeout(AGENT_STOP_WAIT, self.child.wait()).await.is_ok() {
            return;
        }
        self.signal(Signal::TERM);
        if tokio::time::timeout(AGENT_KILL_WAIT, self.child.wait()).await.is_ok() {
            return;
        }
        self.signal(Signal::KILL);
        if let Err(error) = self.child.wait().await {
            tracing::warn!(%error, "a server process was not reaped");
        }
    }

    fn signal(&self, signal: Signal) {
        if let Some(group) = self.group
            && let Err(error) = kill_process_group(group, signal)
        {
            tracing::debug!(%error, "a signal to a server process group failed");
        }
    }
}

impl Drop for Process {
    /// A runner dropped in the middle of a start leaves no process behind.
    fn drop(&mut self) {
        if matches!(self.child.try_wait(), Ok(None)) {
            self.signal(Signal::KILL);
        }
    }
}

/// What an HTTP connection said last: the fixed text of its last transport
/// error, and why its login failed.
#[derive(Default)]
struct Seen {
    error: Mutex<Option<String>>,
    login: Mutex<Option<LoginFault>>,
}

#[derive(Clone, Copy)]
enum LoginFault {
    /// The refresh was refused: the owner logs in again.
    Expired,
    /// The refresh did not reach the login server: retried.
    Unreachable,
}

/// The fixed texts of section 18 that an HTTP error can be.
const HTTP_TEXTS: &[&str] = &[UNREACHABLE, CERTIFICATE, TIMEOUT, NOT_MCP, REFUSED, REDIRECT, LOG_IN];

fn client_error_text(error: &McpClientError, http: bool) -> String {
    let text = match error {
        McpClientError::Timeout => TIMEOUT,
        McpClientError::NotMcp(_) | McpClientError::TooLarge => NOT_MCP,
        McpClientError::Transport(text) if http && HTTP_TEXTS.contains(&text.as_str()) => text.as_str(),
        _ if http => UNREACHABLE,
        _ => SERVER_STOPPED,
    };
    text.to_string()
}

/// The kind of a client error, for the log: the text of `NotMcp` holds the
/// server's own message, which can hold a secret (7.4 rule 2).
fn error_kind(error: &McpClientError) -> &'static str {
    match error {
        McpClientError::Timeout => "timeout",
        McpClientError::NotMcp(_) => "not MCP",
        McpClientError::Closed => "closed",
        McpClientError::TooLarge => "too large",
        McpClientError::Transport(_) => "transport",
    }
}

/// The cause of an HTTP error, for the log, with no URL.
fn http_cause(error: &HttpError) -> &str {
    match error {
        HttpError::Unreachable { cause, .. } | HttpError::Certificate { cause, .. } | HttpError::NotMcp { cause, .. } => cause,
        _ => "",
    }
}

fn http_failure(seen: &Seen, error: &McpClientError) -> Failure {
    let login = *crate::helpers::lock(&seen.login);
    match login {
        Some(LoginFault::Expired) => Failure::waits_for_owner(State::NeedsLogin, LOGIN_EXPIRED),
        Some(LoginFault::Unreachable) => Failure::failed(UNREACHABLE),
        None => {
            let recorded = crate::helpers::lock(&seen.error).clone();
            let text = recorded.unwrap_or_else(|| client_error_text(error, true));
            if text == LOG_IN {
                Failure::waits_for_owner(State::NeedsLogin, LOG_IN)
            } else {
                Failure::failed(&text)
            }
        }
    }
}

/// The HTTP transport, with its errors kept: the client only says that the
/// connection ended, and the state needs the reason (section 18).
struct Watched<T> {
    inner: T,
    seen: Arc<Seen>,
}

impl<T: McpTransport> McpTransport for Watched<T> {
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send {
        self.inner.send(message)
    }

    #[allow(clippy::manual_async_fn)]
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send {
        async move {
            let got = self.inner.recv().await;
            if let Err(error) = &got {
                *crate::helpers::lock(&self.seen.error) = Some(client_error_text(error, true));
            }
            got
        }
    }
}

impl Engine {
    /// Starts a new runner of the server of `row` (state `CONNECTING`),
    /// its entry made when it is new. The old runner is told to stop; the
    /// new one waits for its end.
    fn launch(&self, row: &McpServerRow, memory: &crate::tool_memory::ToolMemory) {
        let (stop_tx, stop_rx) = watch::channel(false);
        let mut entries = self.inner.servers.entries();
        entries.ensure(&row.server_id, &row.name);
        // A stop of the engine set its flag before it halts the servers under
        // this lock: a launch that comes after it (the start task, an upsert)
        // starts nothing, and one that came before is halted by it.
        if self.chats_stopping() {
            tracing::info!(server = %row.name, "the engine stops: the server is not started");
            return;
        }
        let Some(entry) = entries.next(&row.server_id) else { return };
        let generation = entry.generation;
        entry.state = State::Connecting;
        entry.error.clear();
        entry.client = None;
        if let Some(old) = entry.stop.replace(stop_tx) {
            let _ = old.send(true);
        }
        let previous = entry.task.take();
        memory.set_server_state(&row.server_id, State::Connecting);
        let engine = self.clone();
        let id = row.server_id.clone();
        entry.task = Some(tokio::spawn(
            async move { engine.run_server(id, generation, stop_rx, previous).await },
        ));
    }

    /// The runner: connect, keep the connection, retry from `FAILED` (6.4).
    async fn run_server(self, id: String, generation: u64, mut stop: watch::Receiver<bool>, previous: Option<JoinHandle<()>>) {
        if let Some(previous) = previous
            && let Err(error) = previous.await
        {
            tracing::warn!(%error, "the old runner of a server ended badly");
        }
        let mut retry = Retry::new(self.inner.waits.mcp_retry_first, self.inner.waits.mcp_retry_max);
        loop {
            if *stop.borrow() {
                return;
            }
            let row = match self.store(|s| s.mcp_server(&id)) {
                Ok(Some(row)) if row.enabled => row,
                Ok(_) => {
                    // A row that is off or gone: no runner holds it.
                    self.set_state(&id, generation, State::Off, "", None).await;
                    return;
                }
                Err(error) => {
                    tracing::error!(%error, "the row of a server was not read");
                    return;
                }
            };
            if !self.set_state(&id, generation, State::Connecting, "", None).await {
                return;
            }
            // A runner that was told to stop never starts a connection.
            let attempt = tokio::select! {
                biased;
                _ = stopped(&mut stop) => return,
                attempt = self.connect(&row) => attempt,
            };
            let failure = match attempt {
                Ok(mut link) => {
                    let ended = self.keep(&row, generation, &mut link, &mut retry, &mut stop).await;
                    let failure = ended.then(|| link.failure());
                    link.close().await;
                    match failure {
                        Some(failure) => failure,
                        None => return,
                    }
                }
                Err(failure) => failure,
            };
            tracing::info!(server = %row.name, error = %failure.error, "a server is not connected");
            if !self.set_state(&id, generation, failure.state, &failure.error, None).await || !failure.retry {
                return;
            }
            tokio::select! {
                biased;
                _ = stopped(&mut stop) => return,
                _ = tokio::time::sleep(retry.next()) => {}
            }
        }
    }

    /// Holds a connection that got to `READY`. True: it ended by itself;
    /// false: the runner was stopped, or a newer one took its place.
    async fn keep(
        &self,
        row: &McpServerRow,
        generation: u64,
        link: &mut Link,
        retry: &mut Retry,
        stop: &mut watch::Receiver<bool>,
    ) -> bool {
        if let Err(error) = self.apply_tools(row, generation, &link.tools).await {
            tracing::error!(%error, server = %row.name, "the tools of a server were not kept");
        }
        if !self
            .set_state(&row.server_id, generation, State::Ready, "", Some(link.client.clone()))
            .await
        {
            return false;
        }
        tracing::info!(server = %row.name, tools = link.tools.len(), "a server is ready");
        retry.reset();
        loop {
            tokio::select! {
                event = link.events.recv() => match event {
                    // A list that never ends (a `nextCursor` on each page)
                    // must not keep the runner from its stop.
                    Some(ServerEvent::ToolsChanged) => match tokio::select! {
                        biased;
                        _ = stopped(stop) => return false,
                        listed = link.client.list_tools(self.inner.waits.mcp_connect) => listed,
                    } {
                        Ok(tools) => {
                            if let Err(error) = self.apply_tools(row, generation, &tools).await {
                                tracing::error!(%error, server = %row.name, "the new tools of a server were not kept");
                            }
                            if let Err(error) = self.publish_server(&row.server_id, false).await {
                                tracing::warn!(%error, server = %row.name, "a server was not published");
                            }
                        }
                        Err(error) => tracing::warn!(kind = error_kind(&error), server = %row.name, "the new tool list of a server was not read"),
                    },
                    Some(ServerEvent::Closed) | None => return true,
                },
                _ = stopped(stop) => return false,
            }
        }
    }

    async fn connect(&self, row: &McpServerRow) -> Result<Link, Failure> {
        if transport_of(&row.transport) == pb::McpTransport::Http {
            self.connect_http(row).await
        } else {
            self.connect_stdio(row).await
        }
    }

    /// A stdio server (6.2).
    async fn connect_stdio(&self, row: &McpServerRow) -> Result<Link, Failure> {
        let not_started = |what: &str, error: &dyn std::fmt::Display| {
            tracing::warn!(%error, server = %row.name, "{what}");
            Failure::failed(PROGRAM_DID_NOT_START)
        };
        let secrets = self
            .secrets()
            .await
            .map_err(|error| not_started("the secrets were not opened", &error))?;
        let mut env: Vec<(String, String)> = PASSED_VARIABLES
            .iter()
            .filter_map(|name| std::env::var(name).ok().map(|value| (name.to_string(), value)))
            .collect();
        env.push(("PATH".to_string(), self.login_path().await));
        let mut hidden = Vec::new();
        for name in &row.env_names {
            let slot = format!("env:{name}");
            let value = match secrets.get(&row.server_id, &slot).await {
                Ok(Some(value)) if !value.is_empty() => value,
                Ok(_) => return Err(Failure::waits_for_owner(State::Failed, &format!("A secret is missing: {slot}."))),
                Err(error) => {
                    tracing::error!(%error, server = %row.name, "a secret was not read");
                    return Err(Failure::waits_for_owner(State::Failed, &format!("A secret is missing: {slot}.")));
                }
            };
            env.push((name.clone(), value.expose().to_string()));
            hidden.push(value);
        }
        let folder = self.server_folder(&row.server_id);
        make_folder(&folder)
            .await
            .map_err(|error| not_started("the folder of a server was not made", &error))?;
        let log = StderrLog::open(&folder)
            .await
            .map_err(|error| not_started("stderr.log of a server was not opened", &error))?;
        let (program, arguments) = row.command.split_first().ok_or_else(|| Failure::failed(PROGRAM_DID_NOT_START))?;
        let mut child = tokio::process::Command::new(program)
            .args(arguments)
            .env_clear()
            .envs(env)
            .current_dir(&folder)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .process_group(0)
            .kill_on_drop(true)
            .spawn()
            .map_err(|error| not_started("a server program did not start", &error))?;
        let group = child.id().and_then(|pid| i32::try_from(pid).ok()).and_then(Pid::from_raw);
        let (Some(stdin), Some(stdout), Some(stderr)) = (child.stdin.take(), child.stdout.take(), child.stderr.take()) else {
            return Err(Failure::failed(PROGRAM_DID_NOT_START));
        };
        let process = Process { child, group };
        tokio::spawn(copy_stderr(stderr, log, hidden));
        match McpClient::start(
            StdioTransport::new(stdin, stdout),
            bastion_core::BUILD,
            self.inner.waits.mcp_connect,
        )
        .await
        {
            Ok((client, tools, events)) => Ok(Link {
                client,
                tools,
                events,
                process: Some(process),
                seen: None,
            }),
            Err(error) => {
                tracing::warn!(kind = error_kind(&error), server = %row.name, "the handshake of a server failed");
                // The state does not wait for the stop sequence.
                tokio::spawn(process.stop());
                Err(Failure::failed(&client_error_text(&error, false)))
            }
        }
    }

    /// A Streamable HTTP server (6.3), with its login header.
    async fn connect_http(&self, row: &McpServerRow) -> Result<Link, Failure> {
        let seen = Arc::new(Seen::default());
        let secrets = self.secrets().await.map_err(|error| {
            tracing::error!(%error, server = %row.name, "the secrets were not opened");
            Failure::failed(UNREACHABLE)
        })?;
        let slot = |slot: &'static str| async move {
            secrets.get(&row.server_id, slot).await.unwrap_or_else(|error| {
                tracing::error!(%error, server = %row.name, "a secret was not read");
                None
            })
        };
        let mut ordered = None;
        let login = match auth_of(&row.auth) {
            pb::McpAuth::Header => match slot("header").await {
                Some(value) if header_keys::enrolled(&value) => {
                    ordered = Some(header_keys::values(row, value).map_err(|error| {
                        tracing::warn!(code = ?error.code, "Cannot use the saved MCP header keys");
                        Failure::failed("Check the saved header keys for this server.")
                    })?);
                    LoginHeader::None
                }
                Some(value) => LoginHeader::Header {
                    name: row.header_name.clone(),
                    value,
                },
                None => LoginHeader::None,
            },
            pb::McpAuth::Oauth => match slot("oauth").await {
                Some(_) => LoginHeader::Bearer(Arc::new(OAuthTokens {
                    engine: self.clone(),
                    server_id: row.server_id.clone(),
                    name: row.name.clone(),
                    url: row.url.clone(),
                    seen: seen.clone(),
                    discovery: tokio::sync::Mutex::new(None),
                })),
                None => return Err(Failure::waits_for_owner(State::NeedsLogin, LOG_IN)),
            },
            _ => LoginHeader::None,
        };
        let waits = HttpWaits {
            connect: self.inner.waits.mcp_connect,
            answer: self.inner.waits.mcp_call,
        };
        let transport = match ordered {
            Some(values) => HttpTransport::with_header_keys(&row.url, &row.header_name, values, PROTOCOL_VERSION, waits),
            None => HttpTransport::new(&row.url, login, PROTOCOL_VERSION, waits),
        }
        .map_err(|error| {
            tracing::warn!(%error, cause = http_cause(&error), server = %row.name, "the transport of a server was not made");
            Failure::failed(&error.to_string())
        })?;
        let watched = Watched {
            inner: transport,
            seen: seen.clone(),
        };
        match McpClient::start(watched, bastion_core::BUILD, self.inner.waits.mcp_connect).await {
            Ok((client, tools, events)) => Ok(Link {
                client,
                tools,
                events,
                process: None,
                seen: Some(seen),
            }),
            Err(error) => {
                tracing::warn!(kind = error_kind(&error), server = %row.name, "the handshake of a server failed");
                Err(http_failure(&seen, &error))
            }
        }
    }
}

impl Engine {
    /// The rows of `mcp_tool` after a list (4.2 rule 2, 5.1 rule 4), and
    /// `tools_changed` for each organization when the list differs (6.4 rule 1).
    /// Only the runner of `generation` writes them: a runner that is being
    /// replaced writes nothing.
    async fn apply_tools(&self, row: &McpServerRow, generation: u64, tools: &[ServerTool]) -> Result<(), EngineError> {
        let memory = self.tool_memory().await?;
        let listed_ms = now_ms();
        let changed = self.store(|s| {
            let current = self
                .inner
                .servers
                .entries()
                .by_id
                .get(&row.server_id)
                .is_some_and(|entry| entry.generation == generation);
            if !current {
                return Ok(false);
            }
            let Some(now) = s.mcp_server(&row.server_id)? else { return Ok(false) };
            let old: Vec<McpToolRow> = s.mcp_tools()?.into_iter().filter(|t| t.server_id == row.server_id).collect();
            let before: HashMap<String, String> = old
                .iter()
                .filter_map(|t| t.hub_name.clone().map(|hub| (t.tool.clone(), hub)))
                .collect();
            let names: Vec<String> = tools.iter().map(|t| t.name.clone()).collect();
            let hubs = assign_hub_names(&now.name, &names, &before);
            let rows: Vec<McpToolRow> = tools
                .iter()
                .zip(hubs)
                .enumerate()
                .map(|(place, (tool, hub_name))| {
                    if hub_name.is_none() {
                        tracing::warn!(server = %now.name, place, "a tool of a server is left out of the hub: no name, or a name that clashes");
                    }
                    McpToolRow {
                        server_id: row.server_id.clone(),
                        position: place as u32,
                        tool: tool.name.clone(),
                        hub_name,
                        description: tool.description.clone(),
                        input_schema: tool.input_schema.to_string(),
                        read_only: tool.read_only,
                        listed_ms,
                    }
                })
                .collect();
            let same = |a: &McpToolRow, b: &McpToolRow| McpToolRow { listed_ms: 0, ..a.clone() } == McpToolRow { listed_ms: 0, ..b.clone() };
            let changed = old.len() != rows.len() || old.iter().zip(&rows).any(|(a, b)| !same(a, b));
            s.replace_mcp_tools(&row.server_id, &rows)?;
            memory.set_tools(&row.server_id, rows);
            memory.set_tool_states(s.tool_states()?);
            Ok(changed)
        })?;
        if changed {
            self.announce_tools(&self.organization_ids()?);
        }
        Ok(())
    }

    /// Writes the state of the runner of `generation` (the memory under the
    /// same lock, so a newer state is never overwritten), then the event.
    /// False: a newer runner took its place.
    async fn set_state(&self, server_id: &str, generation: u64, state: State, error: &str, client: Option<McpClient>) -> bool {
        let memory = match self.tool_memory().await {
            Ok(memory) => Some(memory),
            Err(error) => {
                tracing::error!(%error, "the tool memory was not loaded");
                None
            }
        };
        {
            let mut entries = self.inner.servers.entries();
            let Some(entry) = entries.by_id.get_mut(server_id) else {
                return false;
            };
            if entry.generation != generation {
                return false;
            }
            entry.state = state;
            entry.error = error.to_string();
            entry.client = client;
            if let Some(memory) = memory {
                memory.set_server_state(server_id, state);
            }
        }
        if let Err(error) = self.publish_server(server_id, false).await {
            tracing::warn!(%error, "a server was not published");
        }
        true
    }

    /// The list of the snapshot and the event of one server, in one
    /// `Registry::publish`. Without `force`, an event only when the server
    /// changed (section 2).
    async fn publish_server(&self, server_id: &str, force: bool) -> Result<pb::McpServer, EngineError> {
        let secrets = match self.secrets().await {
            Ok(secrets) => Some(secrets),
            Err(error) => {
                tracing::error!(%error, "the secrets were not opened");
                None
            }
        };
        let _one = crate::helpers::lock(&self.inner.servers.publishing);
        let list = self.server_list(secrets)?;
        let server = list
            .iter()
            .find(|s| s.server_id == server_id)
            .cloned()
            .ok_or_else(|| EngineError::not_found(format!("no server {server_id}")))?;
        self.registry().publish(|snapshot| {
            let changed = snapshot.mcp_servers.iter().find(|s| s.server_id == server_id) != Some(&server);
            snapshot.mcp_servers = list;
            (force || changed).then(|| Event::McpServerUpserted(server.clone()))
        });
        Ok(server)
    }

    /// Every server as the client sees it, by name.
    fn server_list(&self, secrets: Option<&SecretStore>) -> Result<Vec<pb::McpServer>, EngineError> {
        let (rows, tools) = self.store(|s| Ok((s.mcp_servers()?, s.mcp_tools()?)))?;
        let mut counts: HashMap<&str, u32> = HashMap::new();
        for tool in &tools {
            *counts.entry(tool.server_id.as_str()).or_default() += 1;
        }
        let entries = self.inner.servers.entries();
        Ok(rows
            .iter()
            .map(|row| {
                let (state, error) = match entries.by_id.get(&row.server_id) {
                    Some(entry) => (entry.state, entry.error.clone()),
                    None if row.enabled => (State::Connecting, String::new()),
                    None => (State::Off, String::new()),
                };
                let secrets_set = secrets
                    .map(|secrets| secrets.slots(&row.server_id))
                    .unwrap_or_default()
                    .into_iter()
                    .filter(|slot| slot != "oauth-client")
                    .collect();
                pb::McpServer {
                    server_id: row.server_id.clone(),
                    name: row.name.clone(),
                    transport: transport_of(&row.transport) as i32,
                    command: row.command.clone(),
                    env_names: row.env_names.clone(),
                    url: row.url.clone(),
                    auth: auth_of(&row.auth) as i32,
                    header_name: row.header_name.clone(),
                    enabled: row.enabled,
                    state: state as i32,
                    error,
                    tool_count: counts.get(row.server_id.as_str()).copied().unwrap_or(0),
                    secrets_set,
                    created_ms: row.created_ms,
                }
            })
            .collect())
    }

    /// The row of a server. `NOT_FOUND` for none.
    fn server_row(&self, server_id: &str) -> Result<McpServerRow, EngineError> {
        self.store(|s| s.mcp_server(server_id))?
            .ok_or_else(|| EngineError::not_found(format!("no server {server_id}")))
    }

    fn organization_ids(&self) -> Result<Vec<String>, EngineError> {
        Ok(self.store(|s| s.organizations())?.into_iter().map(|o| o.organization_id).collect())
    }

    /// `tools_changed` for each organization (`workspace_id` empty), then the
    /// hook of 10.6 rule 2.
    fn announce_tools(&self, organizations: &[String]) {
        for organization_id in organizations {
            self.registry().publish(|_| {
                Some(Event::ToolsChanged(pb::ToolsChanged {
                    organization_id: organization_id.clone(),
                    workspace_id: String::new(),
                }))
            });
        }
        for organization_id in organizations {
            self.tools_changed(organization_id, "");
        }
    }

    fn server_folder(&self, server_id: &str) -> PathBuf {
        self.paths().state().join("mcp").join(server_id)
    }

    fn flows(&self) -> &Flows {
        self.inner.servers.flows.get_or_init(|| Flows::new(self.inner.waits.oauth_login))
    }

    /// Each request of section 8 within `MCP_CONNECT_WAIT`.
    fn oauth_waits(&self) -> HttpWaits {
        HttpWaits {
            connect: self.inner.waits.mcp_connect,
            answer: self.inner.waits.mcp_connect,
        }
    }

    /// The `PATH` of the login shell, computed once (6.2 rule 8). A shell
    /// that fails: the engine's own `PATH`, and a log line.
    async fn login_path(&self) -> String {
        self.inner
            .servers
            .login_path
            .get_or_init(|| async {
                match self.read_login_path().await {
                    Ok(path) => path,
                    Err(why) => {
                        tracing::warn!(%why, "the PATH of the login shell was not read; the engine's own is used");
                        std::env::var("PATH").unwrap_or_default()
                    }
                }
            })
            .await
            .clone()
    }

    async fn read_login_path(&self) -> Result<String, String> {
        let shell = tokio::task::spawn_blocking(crate::helpers::login_shell)
            .await
            .map_err(|error| error.to_string())?
            .map_err(|error| error.to_string())?;
        let child = tokio::process::Command::new(shell)
            .arg("-l")
            .arg("-c")
            .arg(format!("printf '\\n{PATH_MARKER}%s' \"$PATH\""))
            .env("HOME", &self.inner.options.home)
            .env_remove("ZDOTDIR")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .map_err(|error| format!("the login shell did not start: {error}"))?;
        let output = tokio::time::timeout(self.inner.waits.mcp_connect, child.wait_with_output())
            .await
            .map_err(|_| "the login shell did not answer in time".to_string())?
            .map_err(|error| format!("the login shell failed: {error}"))?;
        // A profile can print before the marker: the text after the last one counts.
        let text = String::from_utf8_lossy(&output.stdout);
        match text.rsplit_once(PATH_MARKER) {
            Some((_, path)) if !path.is_empty() => Ok(path.to_string()),
            _ => Err("the login shell printed no PATH".to_string()),
        }
    }
}

/// `<root>/state/mcp/<server_id>/` with mode 0700 (6.2 rule 3).
async fn make_folder(folder: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    tokio::fs::DirBuilder::new().recursive(true).mode(0o700).create(folder).await?;
    tokio::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o700)).await
}

/// `stderr.log` of a server (mode 0600), moved to `stderr.log.1` when a
/// write would take it above `MCP_STDERR_LOG_BYTES` (6.2 rule 4).
struct StderrLog {
    folder: PathBuf,
    file: tokio::fs::File,
    size: usize,
}

impl StderrLog {
    async fn open(folder: &Path) -> std::io::Result<StderrLog> {
        let file = open_log(&folder.join("stderr.log"), false).await?;
        let size = file.metadata().await?.len() as usize;
        Ok(StderrLog {
            folder: folder.to_path_buf(),
            file,
            size,
        })
    }

    async fn write(&mut self, line: &[u8]) -> std::io::Result<()> {
        if self.size > 0 && self.size + line.len() > MCP_STDERR_LOG_BYTES {
            tokio::fs::rename(self.folder.join("stderr.log"), self.folder.join("stderr.log.1")).await?;
            self.file = open_log(&self.folder.join("stderr.log"), true).await?;
            self.size = 0;
        }
        self.file.write_all(line).await?;
        self.size += line.len();
        Ok(())
    }
}

async fn open_log(path: &Path, truncate: bool) -> std::io::Result<tokio::fs::File> {
    use std::os::unix::fs::PermissionsExt;
    let file = tokio::fs::OpenOptions::new()
        .create(true)
        .append(!truncate)
        .write(true)
        .truncate(truncate)
        .mode(0o600)
        .open(path)
        .await?;
    file.set_permissions(std::fs::Permissions::from_mode(0o600)).await?;
    Ok(file)
}

/// Reads the stderr of a server in lines into `stderr.log`: each secret
/// replaced, each line cut at `AGENT_STDERR_LINE_MAX` (6.2 rule 4). At most
/// a line and `SECRET_MAX_BYTES` are held in memory.
async fn copy_stderr(stderr: tokio::process::ChildStderr, mut log: StderrLog, hidden: Vec<Secret>) {
    let hidden = with_lines(hidden);
    let keep = AGENT_STDERR_LINE_MAX + SECRET_MAX_BYTES;
    let mut reader = BufReader::new(stderr);
    let mut line: Vec<u8> = Vec::new();
    let mut tail: Vec<u8> = Vec::new();
    // The last `SECRET_MAX_BYTES` bytes of the line as it was read, also
    // the bytes cut from `line`: a secret can start there (6.2 rule 4).
    let mut end: Vec<u8> = Vec::new();
    loop {
        let chunk = match reader.fill_buf().await {
            Ok(chunk) => chunk,
            Err(error) => {
                tracing::warn!(%error, "the stderr of a server was not read");
                break;
            }
        };
        if chunk.is_empty() {
            break;
        }
        let (part, used, ends) = match chunk.iter().position(|&byte| byte == b'\n') {
            Some(end) => (&chunk[..end], end + 1, true),
            None => (chunk, chunk.len(), false),
        };
        let room = keep.saturating_sub(line.len());
        line.extend_from_slice(&part[..part.len().min(room)]);
        end.extend_from_slice(&part[part.len().saturating_sub(SECRET_MAX_BYTES)..]);
        end.drain(..end.len().saturating_sub(SECRET_MAX_BYTES));
        reader.consume(used);
        if ends && !emit(&mut log, &mut tail, &mut line, &mut end, &hidden).await {
            return;
        }
    }
    if !line.is_empty() {
        emit(&mut log, &mut tail, &mut line, &mut end, &hidden).await;
    }
}

/// The secrets, and each line of a secret of two lines or more (a PEM
/// key): `stderr.log` is read in lines, so no line holds such a secret
/// whole. A line shorter than `MCP_SECRET_LINE_MIN_BYTES` stays out: it
/// would hide ordinary text. A secret of one line and a line break
/// (`abc1234\n`) is that one line, hidden whatever its length.
fn with_lines(secrets: Vec<Secret>) -> Vec<Secret> {
    let mut lines = Vec::new();
    for secret in secrets.iter().filter(|secret| secret.expose().contains('\n')) {
        let own: Vec<&str> = secret.expose().lines().map(str::trim).filter(|line| !line.is_empty()).collect();
        let short_too = own.len() == 1;
        lines.extend(
            own.into_iter()
                .filter(|line| short_too || line.len() >= MCP_SECRET_LINE_MIN_BYTES)
                .map(|line| Secret::new(line.to_string())),
        );
    }
    secrets.into_iter().chain(lines).collect()
}

/// Writes one line, its secrets replaced and cut; `read_end` becomes the
/// tail of the next line. False: the log failed.
async fn emit(log: &mut StderrLog, tail: &mut Vec<u8>, line: &mut Vec<u8>, read_end: &mut Vec<u8>, hidden: &[Secret]) -> bool {
    let clean = redact(tail, line, hidden);
    let text = String::from_utf8_lossy(&clean);
    let mut out = bastion_core::text::head(&text, AGENT_STDERR_LINE_MAX).as_bytes().to_vec();
    out.push(b'\n');
    *tail = std::mem::take(read_end);
    line.clear();
    match log.write(&out).await {
        Ok(()) => true,
        Err(error) => {
            tracing::warn!(%error, "stderr.log of a server was not written");
            false
        }
    }
}

/// The bytes of `line` before `AGENT_STDERR_LINE_MAX`, with each secret
/// replaced by `<secret>`, also a secret that starts in `tail` (the end of
/// the line before) and ends in this line. A secret that starts before
/// that limit is whole in `line`, which keeps `SECRET_MAX_BYTES` more; one
/// that starts after it can be cut there and never match, so no byte from
/// past the limit is written, even when the `<secret>`s make the text shorter.
fn redact(tail: &[u8], line: &[u8], hidden: &[Secret]) -> Vec<u8> {
    let joined = [tail, line].concat();
    let mut ranges: Vec<(usize, usize)> = Vec::new();
    for secret in hidden {
        let needle = secret.expose().as_bytes();
        if needle.is_empty() || needle.len() > joined.len() {
            continue;
        }
        for start in 0..=joined.len() - needle.len() {
            let end = start + needle.len();
            if end > tail.len() && joined[start..end] == *needle {
                ranges.push((start.saturating_sub(tail.len()), end - tail.len()));
            }
        }
    }
    ranges.sort_unstable();
    let limit = line.len().min(AGENT_STDERR_LINE_MAX);
    let mut out = Vec::with_capacity(limit);
    let mut at = 0;
    for (start, end) in ranges {
        if start >= limit {
            break;
        }
        if end <= at {
            continue;
        }
        if start >= at {
            out.extend_from_slice(&line[at..start]);
            out.extend_from_slice(HIDDEN);
        }
        at = end;
    }
    if at < limit {
        out.extend_from_slice(&line[at..limit]);
    }
    out
}

/// The access token of an OAuth server, from the protected store, refreshed
/// when it ends soon or after a `401` (8.4).
struct OAuthTokens {
    engine: Engine,
    server_id: String,
    name: String,
    url: String,
    seen: Arc<Seen>,
    /// Found at the first refresh. Its lock is the one refresh at a time of 8.4 rule 3.
    discovery: tokio::sync::Mutex<Option<Discovery>>,
}

type TokenFuture<'a> = Pin<Box<dyn Future<Output = Result<Secret, HttpError>> + Send + 'a>>;

impl OAuthTokens {
    async fn stored(&self) -> Result<Token, HttpError> {
        // A connection of an older URL never sends the token of the new one (6.1).
        match self.engine.store(|s| s.mcp_server(&self.server_id)) {
            Ok(Some(row)) if row.url == self.url => {}
            Ok(_) => return Err(HttpError::NeedsLogin),
            Err(error) => {
                tracing::error!(%error, server = %self.name, "the row of a server was not read");
                return Err(HttpError::NeedsLogin);
            }
        }
        let secrets = self.engine.secrets().await.map_err(|error| {
            tracing::error!(%error, server = %self.name, "the secrets were not opened");
            HttpError::NeedsLogin
        })?;
        match secrets.get(&self.server_id, "oauth").await {
            Ok(Some(value)) => Token::from_secret(&value).map_err(|error| {
                tracing::error!(%error, server = %self.name, "the stored token does not parse");
                HttpError::NeedsLogin
            }),
            Ok(None) => Err(HttpError::NeedsLogin),
            Err(error) => {
                tracing::error!(%error, server = %self.name, "the token was not read");
                Err(HttpError::NeedsLogin)
            }
        }
    }

    fn ends_soon(token: &Token) -> bool {
        token.expires_at_ms != 0 && token.expires_at_ms < now_ms().saturating_add(OAUTH_REFRESH_EARLY.as_millis() as u64)
    }

    async fn current(&self) -> Result<Secret, HttpError> {
        let token = self.stored().await?;
        if Self::ends_soon(&token) {
            return self.renew(&token.access_token).await;
        }
        Ok(token.access_token)
    }

    /// What the store holds when it is no longer the token `sent`: a newer
    /// token, or no token (a log out).
    async fn replaced(&self, sent: &Token) -> Option<Result<Secret, HttpError>> {
        match self.stored().await {
            Ok(now) if now.access_token == sent.access_token && now.refresh_token == sent.refresh_token => None,
            Ok(now) => Some(Ok(now.access_token)),
            Err(error) => Some(Err(error)),
        }
    }

    fn fault(&self, fault: LoginFault) {
        *crate::helpers::lock(&self.seen.login) = Some(fault);
    }

    /// One refresh at a time. The token is read again after the wait: a
    /// refresh that ran meanwhile replaced it, and a server that rotates
    /// refresh tokens refuses the old one (`400`). So the refresh token sent
    /// is always the one in the store now.
    async fn renew(&self, used: &Secret) -> Result<Secret, HttpError> {
        let mut discovery = self.discovery.lock().await;
        let token = self.stored().await?;
        if token.access_token != *used && !Self::ends_soon(&token) {
            return Ok(token.access_token);
        }
        let unreachable = |cause: &str| HttpError::Unreachable {
            at: String::new(),
            cause: cause.to_string(),
        };
        let found = match discovery.as_ref() {
            Some(found) => found.clone(),
            None => match oauth::discover(&self.url, self.engine.oauth_waits()).await {
                Ok(found) => discovery.insert(found).clone(),
                Err(error) => {
                    tracing::warn!(%error, server = %self.name, "the login data of a server was not found for a refresh");
                    self.fault(LoginFault::Unreachable);
                    return Err(unreachable("the login data was not found"));
                }
            },
        };
        // The refresh token and the client go only to the token endpoint of
        // the login (7.4 rule 3): a server that now names another login
        // server needs a new login.
        match self.engine.store(|s| s.mcp_server(&self.server_id)) {
            Ok(Some(row)) if row.oauth_issuer == found.issuer => {}
            Ok(_) => {
                tracing::warn!(server = %self.name, "the login server of a server is not the one of its login");
                self.fault(LoginFault::Expired);
                return Err(HttpError::NeedsLogin);
            }
            Err(error) => {
                tracing::error!(%error, server = %self.name, "the row of a server was not read");
                return Err(HttpError::NeedsLogin);
            }
        }
        let secrets = self.engine.secrets().await.map_err(|_| HttpError::NeedsLogin)?;
        let client = match secrets.get(&self.server_id, "oauth-client").await {
            Ok(Some(value)) => OAuthClient::from_secret(&value).ok(),
            _ => None,
        };
        let Some(client) = client else {
            self.fault(LoginFault::Expired);
            return Err(HttpError::NeedsLogin);
        };
        let refreshed = oauth::refresh(&found, &client, &token, now_ms(), self.engine.oauth_waits()).await;
        // A login that finished meanwhile wrote a newer token, or the owner
        // logged out: that stays.
        if let Some(now) = self.replaced(&token).await {
            return now;
        }
        match refreshed {
            Ok(fresh) => match secrets.put(&self.server_id, "oauth", &fresh.to_secret()).await {
                Ok(()) => Ok(fresh.access_token),
                Err(error) => {
                    // 7.3: a refresh that cannot write its token gives NEEDS_LOGIN.
                    tracing::error!(%error, server = %self.name, "a refreshed token was not stored");
                    self.fault(LoginFault::Expired);
                    Err(HttpError::NeedsLogin)
                }
            },
            Err(OAuthError::LoginAgain) => {
                if let Err(error) = secrets.remove(&self.server_id, "oauth").await {
                    tracing::error!(%error, server = %self.name, "a refused token was not removed");
                }
                self.fault(LoginFault::Expired);
                Err(HttpError::NeedsLogin)
            }
            Err(error) => {
                // A network fault: FAILED and a retry; the token stays (8.4 rule 4).
                tracing::warn!(%error, server = %self.name, "a token was not refreshed");
                self.fault(LoginFault::Unreachable);
                Err(unreachable("the refresh failed"))
            }
        }
    }
}

impl TokenSource for OAuthTokens {
    fn token(&self) -> TokenFuture<'_> {
        Box::pin(self.current())
    }

    fn refused(&self, token: &Secret) -> TokenFuture<'_> {
        let used = token.clone();
        Box::pin(async move { self.renew(&used).await })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(transport: &str, url: &str, auth: &str, command: &[&str], env: &[&str]) -> McpServerRow {
        McpServerRow {
            server_id: "s".into(),
            name: "n".into(),
            transport: transport.into(),
            command: command.iter().map(|c| c.to_string()).collect(),
            env_names: env.iter().map(|e| e.to_string()).collect(),
            url: url.into(),
            auth: auth.into(),
            header_name: String::new(),
            enabled: true,
            oauth_issuer: String::new(),
            oauth_redirect_uri: String::new(),
            created_ms: 0,
        }
    }

    /// Code check 2, finding 11: when the call ended already, the work of
    /// the call is never polled, so no `tools/call` goes out. The old
    /// `select!` polled its branches in a random order.
    #[tokio::test]
    async fn e410_an_ended_call_sends_nothing() {
        for _ in 0..64 {
            let polled = std::sync::atomic::AtomicBool::new(false);
            let work = async {
                polled.store(true, std::sync::atomic::Ordering::SeqCst);
            };
            assert!(unless_ended(std::future::ready(()), work).await.is_none());
            assert!(!polled.load(std::sync::atomic::Ordering::SeqCst));
        }
        assert_eq!(unless_ended(std::future::pending(), async { 7 }).await, Some(7));
    }

    /// Brief "chats", item 10: the tables give the names and the values of
    /// the four `match`es that they replace.
    #[test]
    fn fix_chats_the_stored_names_of_transports_and_auths() {
        assert_eq!(name_in(&TRANSPORTS, pb::McpTransport::Http), "http");
        assert_eq!(name_in(&TRANSPORTS, pb::McpTransport::Stdio), "stdio");
        assert_eq!(name_in(&TRANSPORTS, pb::McpTransport::Unspecified), "stdio");
        assert_eq!(name_in(&AUTHS, pb::McpAuth::Header), "header");
        assert_eq!(name_in(&AUTHS, pb::McpAuth::Oauth), "oauth");
        assert_eq!(name_in(&AUTHS, pb::McpAuth::Unspecified), "none");
        assert_eq!(transport_of("http"), pb::McpTransport::Http);
        assert_eq!(transport_of("stdio"), pb::McpTransport::Stdio);
        assert_eq!(transport_of("ftp"), pb::McpTransport::Unspecified);
        assert_eq!(auth_of("none"), pb::McpAuth::None);
        assert_eq!(auth_of("oauth"), pb::McpAuth::Oauth);
        assert_eq!(auth_of(""), pb::McpAuth::Unspecified);
    }

    #[test]
    fn e410_url_origin_has_its_port() {
        let a = url_parts("https://Example.com/mcp").expect("valid");
        let b = url_parts("https://example.com:443/other?x=1").expect("valid");
        assert_eq!(a.origin, b.origin);
        assert_ne!(a.rest, b.rest);
        assert!(url_parts("http://localhost:8080/mcp").is_some());
        assert!(url_parts("http://[::1]/mcp").is_some());
        assert!(url_parts("http://10.0.0.1/mcp").is_none());
        assert!(url_parts("https://example.com:99999/mcp").is_none());
    }

    #[test]
    fn e410_new_path_keeps_header_new_origin_drops_it() {
        let slots: Vec<String> = ["header", "oauth", "oauth-client"].map(String::from).to_vec();
        let old = row("http", "https://a.com/mcp", "header", &[], &[]);
        let (lost, reset) = lost_trust(&old, &row("http", "https://a.com/v2", "header", &[], &[]), &slots);
        assert_eq!((lost, reset), (vec!["oauth".to_string(), "oauth-client".to_string()], false));
        let (lost, reset) = lost_trust(&old, &row("http", "https://b.com/mcp", "header", &[], &[]), &slots);
        assert_eq!(lost.len(), 3);
        assert!(reset);
    }

    #[test]
    fn e410_env_name_that_leaves_loses_its_secret() {
        let slots: Vec<String> = ["env:A", "env:B"].map(String::from).to_vec();
        let old = row("stdio", "", "none", &["x"], &["A", "B"]);
        let (lost, reset) = lost_trust(&old, &row("stdio", "", "none", &["x", "y"], &["A"]), &slots);
        assert_eq!((lost, reset), (vec!["env:B".to_string()], false));
        let (lost, reset) = lost_trust(&old, &row("stdio", "", "none", &["z"], &["A", "B"]), &slots);
        assert_eq!((lost.len(), reset), (2, true));
    }

    #[test]
    fn e410_redact_catches_a_split_secret() {
        let hidden = [Secret::new("abcdef".to_string())];
        assert_eq!(redact(b"", b"token is abcdef!", &hidden), b"token is <secret>!".to_vec());
        assert_eq!(redact(b"xxabc", b"def tail", &hidden), b"<secret> tail".to_vec());
        assert_eq!(redact(b"", b"abcdefabcdef", &hidden), b"<secret><secret>".to_vec());
        assert_eq!(redact(b"abcdef", b"plain", &hidden), b"plain".to_vec());
    }

    /// Brief "chats", item 3: each line of a secret with line breaks is
    /// hidden, its spaces and `\r` trimmed; a short line is not, so the
    /// text around it stays.
    #[test]
    fn fix_chats_each_long_line_of_a_secret_is_hidden() {
        let hidden = with_lines(vec![
            Secret::new("one-long-line\r\nend\n  second-long-line  \n".to_string()),
            Secret::new("plain-token".to_string()),
        ]);
        let shown = |line: &str| String::from_utf8(redact(b"", line.as_bytes(), &hidden)).expect("UTF-8");
        assert_eq!(shown("key one-long-line\r"), "key <secret>\r");
        assert_eq!(shown("second-long-line"), "<secret>");
        assert_eq!(shown("the end of plain-token"), "the end of <secret>");
        assert_eq!(hidden.len(), 4);
    }

    /// The check of "chats": a secret of one line and a line break is that
    /// line, hidden whatever its length. The old code kept out its line as
    /// shorter than `MCP_SECRET_LINE_MIN_BYTES`, so it was written in clear.
    #[test]
    fn fix_agents_engine_a_one_line_secret_with_a_line_break_is_hidden_whole() {
        let hidden = with_lines(vec![Secret::new("abc1234\n".to_string())]);
        let shown = |line: &str| String::from_utf8(redact(b"", line.as_bytes(), &hidden)).expect("UTF-8");
        assert_eq!(shown("key abc1234"), "key <secret>");
        // Two short lines are still not hidden one by one.
        let hidden = with_lines(vec![Secret::new("abc\ndef\n".to_string())]);
        assert_eq!(String::from_utf8(redact(b"", b"abc def", &hidden)).expect("UTF-8"), "abc def");
    }

    /// Code check 3, finding 9: a line full of one secret is kept up to
    /// `AGENT_STDERR_LINE_MAX + SECRET_MAX_BYTES`, so its last copy there is
    /// cut and never matches. The old code wrote the text cut at the limit
    /// after the `<secret>`s made it shorter, so that cut copy came in
    /// clear; now only the bytes before the limit are written.
    #[test]
    fn e410_a_cut_secret_past_the_limit_is_not_written() {
        let token = "s3cr3t-0123456789-abcdefghijklmnopqrstuvw";
        assert_eq!(token.len(), 41);
        let hidden = [Secret::new(token.to_string())];
        let raw = token.repeat(600);
        let kept = &raw.as_bytes()[..AGENT_STDERR_LINE_MAX + SECRET_MAX_BYTES];
        let clean = redact(b"", kept, &hidden);
        // The copies that start before the limit: 99 whole, and the 100th
        // that the limit crosses, whole in what was kept.
        assert_eq!(clean, HIDDEN.repeat(AGENT_STDERR_LINE_MAX.div_ceil(token.len())));
        assert!(!String::from_utf8_lossy(&clean).contains("s3cr3t"));
        // The bytes before the limit stay as they were.
        let plain = "x".repeat(AGENT_STDERR_LINE_MAX + 10);
        assert_eq!(
            redact(b"", plain.as_bytes(), &hidden),
            plain.as_bytes()[..AGENT_STDERR_LINE_MAX].to_vec()
        );
    }

    /// An engine on a temp root, with no tools.
    async fn engine(dir: &Path) -> Engine {
        let paths = bastion_core::Paths::new(dir.join("root"));
        std::fs::create_dir_all(dir.join("root/state")).expect("state");
        let store: bastion_store::SharedStore = Arc::new(Mutex::new(bastion_store::Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = bastion_term::registry::RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = bastion_term::registry::Registry::load(options).await.expect("the registry");
        Engine::start(crate::engine::EngineOptions {
            paths,
            store,
            registry,
            tools: Err(EngineError::not_found("no tools in this test")),
            home: dir.join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine")
    }

    /// A stdio server that is off, so no runner starts.
    fn off_server(name: &str, env: &[&str]) -> pb::McpServer {
        pb::McpServer {
            server_id: bastion_protocol::ids::new_id(),
            name: name.into(),
            transport: pb::McpTransport::Stdio as i32,
            command: vec!["/bin/cat".into()],
            env_names: env.iter().map(|e| e.to_string()).collect(),
            auth: pb::McpAuth::None as i32,
            enabled: false,
            ..Default::default()
        }
    }

    async fn header_fixture(engine: &Engine) -> Result<(pb::McpServer, pb::McpHeaderKeys), EngineError> {
        let config = pb::McpServer {
            server_id: bastion_protocol::ids::new_id(),
            name: "checks".into(),
            transport: pb::McpTransport::Http as i32,
            url: "https://example.invalid/tools".into(),
            auth: pb::McpAuth::Header as i32,
            header_name: "X-Api-Key".into(),
            enabled: false,
            ..Default::default()
        };
        let row = engine.upsert_mcp_server(pb::UpsertMcpServer { server: Some(config) }).await?;
        let read = pb::McpHeaderKeys {
            target: Some(pb::McpHeaderTarget {
                server_id: row.server_id.clone(),
                url: row.url.clone(),
                header_name: row.header_name.clone(),
                created_ms: row.created_ms,
            }),
            action: Some(pb::mcp_header_keys::Action::Read(pb::Done {})),
            ..Default::default()
        };
        Ok((row, read))
    }

    fn header_edit(list: &pb::McpHeaderList, action: pb::mcp_header_keys::Action) -> pb::McpHeaderKeys {
        pb::McpHeaderKeys {
            target: list.target.clone(),
            expected_revision: list.revision.clone(),
            action: Some(action),
        }
    }

    fn header_add(name: &str) -> pb::mcp_header_keys::Action {
        pb::mcp_header_keys::Action::Add(pb::McpHeaderValue {
            name: name.into(),
            value: bastion_protocol::ids::new_id(),
            ..Default::default()
        })
    }

    #[tokio::test]
    async fn e4110_check_priority_and_expose_only_labels_after_promoting_an_original() -> Result<(), Box<dyn std::error::Error>> {
        use pb::mcp_header_keys::Action;
        let temp = tempfile::tempdir()?;
        let engine = engine(temp.path()).await;
        let (row, read) = header_fixture(&engine).await?;
        let initial = engine.mcp_header_keys(read.clone()).await?;
        assert!(initial.keys.is_empty());
        let primary = pb::SetMcpSecret {
            server_id: row.server_id.clone(),
            slot: "header".into(),
            seen_target: row.url.clone(),
            value: bastion_protocol::ids::new_id(),
        };
        engine.set_mcp_secret(primary.clone()).await?;
        assert!(engine.mcp_header_keys(header_edit(&initial, header_add("Too late"))).await.is_err());
        let original = engine.mcp_header_keys(read.clone()).await?;
        assert_eq!(
            original.keys,
            [pb::McpHeaderKey {
                key_id: "primary".into(),
                name: "Original".into()
            }]
        );
        let add = header_edit(&original, header_add("Overflow"));
        let both = engine.mcp_header_keys(add.clone()).await?;
        assert!(engine.mcp_header_keys(add).await.is_err());
        assert!(engine.set_mcp_secret(primary.clone()).await.is_err());
        assert!(
            engine
                .set_mcp_secret(pb::SetMcpSecret {
                    value: String::new(),
                    ..primary.clone()
                })
                .await
                .is_err()
        );
        let id = both.keys[1].key_id.clone();
        let rename = Action::Rename(pb::McpHeaderKey {
            key_id: id.clone(),
            name: "Weekend".into(),
        });
        let named = engine.mcp_header_keys(header_edit(&both, rename)).await?;
        let mut order: Vec<_> = named.keys.iter().map(|key| key.key_id.clone()).collect();
        order.reverse();
        let sorted = engine
            .mcp_header_keys(header_edit(&named, Action::Order(pb::McpHeaderOrder { key_ids: order })))
            .await?;
        assert_eq!(sorted.keys[0].name, "Weekend");
        let replacement = bastion_protocol::ids::new_id();
        let replace = Action::Replace(pb::McpHeaderValue {
            key_id: id.clone(),
            name: String::new(),
            value: replacement.clone(),
        });
        let current = engine.mcp_header_keys(header_edit(&sorted, replace)).await?;
        assert_eq!(engine.mcp_header_keys(read.clone()).await?, current);
        let store = engine.secrets().await?;
        let (_, slot) = store.header_snapshot(&row.server_id)?;
        let values = header_keys::values(&engine.server_row(&row.server_id)?, slot.ok_or("no enrolled list")?)?;
        assert_eq!(values.len(), 2);
        assert!(values[0].expose() == replacement && values[1].expose() == primary.value);
        let one = engine.mcp_header_keys(header_edit(&current, Action::RemoveId(id))).await?;
        assert_eq!(one.keys, original.keys);
        let empty = engine
            .mcp_header_keys(header_edit(&one, Action::RemoveId("primary".into())))
            .await?;
        assert!(empty.keys.is_empty() && store.header_snapshot(&row.server_id)?.1.is_none());
        Ok(())
    }

    #[tokio::test]
    async fn e4110_check_each_target_field_and_retire_a_list_on_same_origin_edits() -> Result<(), Box<dyn std::error::Error>> {
        use pb::mcp_header_keys::Action;
        let temp = tempfile::tempdir()?;
        let engine = engine(temp.path()).await;
        let (mut row, mut read) = header_fixture(&engine).await?;
        let empty = engine.mcp_header_keys(read.clone()).await?;
        let current = engine.mcp_header_keys(header_edit(&empty, header_add("Day"))).await?;
        let id = current.keys[0].key_id.clone();
        let duplicates = Action::Order(pb::McpHeaderOrder {
            key_ids: vec![id.clone(), id],
        });
        for action in [
            duplicates,
            header_add("DAY"),
            header_add(" bad"),
            header_add("a\nb"),
            Action::RemoveId("missing".into()),
        ] {
            assert!(engine.mcp_header_keys(header_edit(&current, action)).await.is_err());
        }
        let stored = engine.secrets().await?;
        let saved = stored.header_snapshot(&row.server_id)?.1.ok_or("no enrolled list")?;
        let original = engine.server_row(&row.server_id)?;
        let mut changed = original.clone();
        changed.created_ms += 1;
        assert!(header_keys::values(&changed, saved.clone()).is_err());
        changed = original.clone();
        changed.server_id = bastion_protocol::ids::new_id();
        assert!(header_keys::values(&changed, saved.clone()).is_err());
        let mut bad = read.clone();
        bad.target.as_mut().ok_or("missing target")?.created_ms += 1;
        assert!(engine.mcp_header_keys(bad).await.is_err());
        assert_eq!(engine.mcp_header_keys(read.clone()).await?, current);
        for change_header in [false, true] {
            if change_header {
                row.header_name = "X-Other".into();
            } else {
                row.url.push_str("/changed");
            }
            row = engine.upsert_mcp_server(pb::UpsertMcpServer { server: Some(row) }).await?;
            assert!(engine.mcp_header_keys(read.clone()).await.is_err());
            assert!(stored.header_snapshot(&row.server_id)?.1.is_none());
            assert!(header_keys::values(&engine.server_row(&row.server_id)?, saved.clone()).is_err());
            let target = read.target.as_mut().ok_or("missing target")?;
            target.header_name = row.header_name.clone();
            target.url = row.url.clone();
            let list = engine.mcp_header_keys(read.clone()).await?;
            engine.mcp_header_keys(header_edit(&list, header_add("Day"))).await?;
        }
        stored.put(&row.server_id, "header", &Secret::new("\0invalid".to_string())).await?;
        assert!(engine.mcp_header_keys(read).await.is_err());
        Ok(())
    }

    #[tokio::test]
    async fn e4114_a_failed_header_retirement_keeps_the_original_server() -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let engine = engine(temp.path()).await;
        let (mut row, read) = header_fixture(&engine).await?;
        let empty = engine.mcp_header_keys(read.clone()).await?;
        let current = engine.mcp_header_keys(header_edit(&empty, header_add("Local"))).await?;
        let blocked = engine.paths().state().join("secrets/secrets.json.new");
        tokio::fs::create_dir(&blocked).await?;
        row.url.push_str("/changed");
        let attempted = engine.upsert_mcp_server(pb::UpsertMcpServer { server: Some(row) }).await;
        tokio::fs::remove_dir(&blocked).await?;
        assert!(attempted.is_err());
        assert_eq!(engine.mcp_header_keys(read).await?, current);
        Ok(())
    }

    /// Brief "chats", item 1: `set_mcp_secret` checks its slot against the
    /// row that it reads under `trust`, so an upsert that holds `trust`
    /// (here: the test, which changes the row meanwhile) comes whole before
    /// or after it. The old code wrote `env:A` for a row that no longer
    /// takes it.
    #[tokio::test(flavor = "multi_thread")]
    async fn fix_chats_a_secret_is_checked_against_the_row_under_trust() {
        let dir = tempfile::Builder::new().prefix("pwfc1").tempdir_in("/tmp").expect("temp dir");
        let engine = engine(dir.path()).await;
        let server = off_server("one", &["A"]);
        engine
            .upsert_mcp_server(pb::UpsertMcpServer {
                server: Some(server.clone()),
            })
            .await
            .expect("made");
        let trust = engine.inner.servers.trust.lock().await;
        let set = tokio::spawn({
            let engine = engine.clone();
            let server_id = server.server_id.clone();
            async move {
                engine
                    .set_mcp_secret(pb::SetMcpSecret {
                        server_id,
                        slot: "env:A".into(),
                        value: "value".into(),
                        seen_target: String::new(),
                    })
                    .await
            }
        });
        // Time for the old code to read the row, check it and write.
        tokio::time::sleep(Duration::from_millis(300)).await;
        let mut row = engine.store(|s| s.mcp_server(&server.server_id)).expect("read").expect("the row");
        row.env_names = vec!["B".into()];
        engine.store(|s| s.upsert_mcp_server(&row, false, now_ms())).expect("written");
        drop(trust);
        let refused = set.await.expect("the task").expect_err("env:A is not a slot of the row of now");
        assert_eq!(refused.code, ErrorCode::InvalidArgument);
        let slots = engine.secrets().await.expect("secrets").slots(&server.server_id);
        assert!(slots.is_empty(), "{slots:?}");
        engine.stop_agents().await;
    }

    /// Brief "chats", item 2: `remove_mcp_server` makes the list of the
    /// snapshot under `publishing`, so a state written meanwhile (here: by
    /// the test, which holds `publishing`) is not put back to an older one.
    #[tokio::test(flavor = "multi_thread")]
    #[allow(clippy::await_holding_lock)] // The test holds `publishing` on purpose while the remove waits for it.
    async fn fix_chats_a_remove_publishes_the_states_of_now() {
        let dir = tempfile::Builder::new().prefix("pwfc2").tempdir_in("/tmp").expect("temp dir");
        let engine = engine(dir.path()).await;
        let (gone, stays) = (off_server("gone", &[]), off_server("stays", &[]));
        for server in [&gone, &stays] {
            engine
                .upsert_mcp_server(pb::UpsertMcpServer {
                    server: Some(server.clone()),
                })
                .await
                .expect("made");
        }
        let publishing = crate::helpers::lock(&engine.inner.servers.publishing);
        let remove = tokio::spawn({
            let engine = engine.clone();
            let server_id = gone.server_id.clone();
            async move { engine.remove_mcp_server(&server_id).await }
        });
        // Time for the old code to make its list before it waits.
        tokio::time::sleep(Duration::from_millis(300)).await;
        if let Some(entry) = engine.inner.servers.entries().by_id.get_mut(&stays.server_id) {
            entry.state = State::Failed;
            entry.error = SERVER_STOPPED.to_string();
        }
        drop(publishing);
        remove.await.expect("the task").expect("removed");
        let snapshot = engine.registry().host_snapshot();
        let listed: Vec<(&str, i32)> = snapshot.mcp_servers.iter().map(|s| (s.name.as_str(), s.state)).collect();
        assert_eq!(listed, [("stays", State::Failed as i32)]);
        engine.stop_agents().await;
    }

    /// The check of "chats": a secret whose `seen_target` is no longer
    /// where the server points is refused with the text of CONTRACTS-4.md;
    /// the same target or an empty one is taken.
    #[tokio::test(flavor = "multi_thread")]
    async fn fix_agents_engine_a_secret_for_a_target_that_changed_is_refused() {
        let dir = tempfile::Builder::new().prefix("pwae1").tempdir_in("/tmp").expect("temp dir");
        let engine = engine(dir.path()).await;
        let program = off_server("program", &["A"]);
        let site = pb::McpServer {
            server_id: bastion_protocol::ids::new_id(),
            name: "site".into(),
            transport: pb::McpTransport::Http as i32,
            url: "https://a.example.com/mcp".into(),
            auth: pb::McpAuth::Header as i32,
            header_name: "X-Api-Key".into(),
            enabled: false,
            ..Default::default()
        };
        for server in [&program, &site] {
            engine
                .upsert_mcp_server(pb::UpsertMcpServer {
                    server: Some(server.clone()),
                })
                .await
                .expect("made");
        }
        let set = |server: &pb::McpServer, slot: &str, seen: &str| pb::SetMcpSecret {
            server_id: server.server_id.clone(),
            slot: slot.into(),
            value: "value".into(),
            seen_target: seen.into(),
        };
        for (server, slot, other, same) in [
            (&program, "env:A", "/bin/other", "/bin/cat"),
            (&site, "header", "https://b.example.com/mcp", "https://a.example.com/mcp"),
        ] {
            let refused = engine.set_mcp_secret(set(server, slot, other)).await.expect_err("it changed");
            assert_eq!(refused.code, ErrorCode::FailedPrecondition, "{slot}");
            assert_eq!(refused.message, SERVER_CHANGED);
            let slots = engine.secrets().await.expect("secrets").slots(&server.server_id);
            assert!(slots.is_empty(), "{slot}: {slots:?}");
            engine.set_mcp_secret(set(server, slot, same)).await.expect("the same target");
            engine.set_mcp_secret(set(server, slot, "")).await.expect("not checked");
        }
        engine.stop_agents().await;
    }

    /// The check of "chats": `remove_mcp_server` holds `trust` from the
    /// delete of the row to the removal of its secrets, so a secret written
    /// under `trust` meanwhile (here: by the test, as `set_mcp_secret` does)
    /// is removed too. The old code removed them before that write, and
    /// the secret stayed for a new server with the same ID.
    #[tokio::test(flavor = "multi_thread")]
    async fn fix_agents_engine_a_secret_set_during_a_remove_does_not_stay() {
        let dir = tempfile::Builder::new().prefix("pwae2").tempdir_in("/tmp").expect("temp dir");
        let engine = engine(dir.path()).await;
        let server = off_server("gone", &["A"]);
        engine
            .upsert_mcp_server(pb::UpsertMcpServer {
                server: Some(server.clone()),
            })
            .await
            .expect("made");
        let trust = engine.inner.servers.trust.lock().await;
        let remove = tokio::spawn({
            let engine = engine.clone();
            let server_id = server.server_id.clone();
            async move { engine.remove_mcp_server(&server_id).await }
        });
        // Time for the old code to remove the row and the secrets.
        tokio::time::sleep(Duration::from_millis(300)).await;
        let secrets = engine.secrets().await.expect("secrets");
        secrets
            .put(&server.server_id, "env:A", &Secret::new("value".to_string()))
            .await
            .expect("written");
        drop(trust);
        remove.await.expect("the task").expect("removed");
        let slots = engine.secrets().await.expect("secrets").slots(&server.server_id);
        assert!(slots.is_empty(), "{slots:?}");
        engine.stop_agents().await;
    }

    /// The check of wave 2, nit 5: `set_mcp_secret` starts the server
    /// under `trust`, and `remove_mcp_server` stops the runner under it,
    /// so a remove that waited for a secret leaves no process of the
    /// deleted server.
    #[tokio::test(flavor = "multi_thread")]
    async fn fix_agents_engine_a_server_started_by_a_secret_is_stopped_by_a_remove() {
        let dir = tempfile::Builder::new().prefix("pwae4").tempdir_in("/tmp").expect("temp dir");
        let engine = engine(dir.path()).await;
        let pids = dir.path().join("pids");
        let program = dir.path().join("server.sh");
        std::fs::write(&program, format!("#!/bin/sh\necho $$ >> '{}'\nexec sleep 30\n", pids.display())).expect("script");
        std::fs::set_permissions(&program, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let server = pb::McpServer {
            command: vec![program.to_string_lossy().into_owned()],
            enabled: true,
            ..off_server("live", &["A"])
        };
        engine
            .upsert_mcp_server(pb::UpsertMcpServer {
                server: Some(server.clone()),
            })
            .await
            .expect("made");
        let trust = engine.inner.servers.trust.lock().await;
        let set = tokio::spawn({
            let engine = engine.clone();
            let server_id = server.server_id.clone();
            async move {
                engine
                    .set_mcp_secret(pb::SetMcpSecret {
                        server_id,
                        slot: "env:A".into(),
                        value: "value".into(),
                        seen_target: String::new(),
                    })
                    .await
            }
        });
        tokio::time::sleep(Duration::from_millis(200)).await;
        let remove = tokio::spawn({
            let engine = engine.clone();
            let server_id = server.server_id.clone();
            async move { engine.remove_mcp_server(&server_id).await }
        });
        tokio::time::sleep(Duration::from_millis(200)).await;
        drop(trust);
        let _ = set.await.expect("the task");
        remove.await.expect("the task").expect("removed");
        assert!(!engine.inner.servers.entries().by_id.contains_key(&server.server_id));
        // Every process the server ran ends.
        let deadline = std::time::Instant::now() + Duration::from_secs(10);
        loop {
            let alive: Vec<i32> = std::fs::read_to_string(&pids)
                .unwrap_or_default()
                .lines()
                .filter_map(|pid| pid.trim().parse().ok())
                .filter(|pid| rustix::process::test_kill_process(rustix::process::Pid::from_raw(*pid).expect("a pid")).is_ok())
                .collect();
            if alive.is_empty() {
                break;
            }
            assert!(
                std::time::Instant::now() < deadline,
                "a process of the deleted server runs: {alive:?}"
            );
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        engine.stop_agents().await;
    }

    #[test]
    fn e410_header_name_checks() {
        let base = pb::McpServer {
            server_id: bastion_protocol::ids::new_id(),
            name: "web".into(),
            transport: pb::McpTransport::Http as i32,
            url: "https://example.com/mcp".into(),
            auth: pb::McpAuth::Header as i32,
            header_name: "X-Api-Key".into(),
            enabled: true,
            ..Default::default()
        };
        assert!(check_server(&base).is_ok());
        for bad in ["Accept", "X:Key", "X Key", ""] {
            let server = pb::McpServer {
                header_name: bad.into(),
                ..base.clone()
            };
            assert!(check_server(&server).is_err(), "{bad}");
        }
    }
}
