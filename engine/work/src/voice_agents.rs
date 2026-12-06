//! Voice brain process drivers for Codex (`codex app-server`) and ACP agents
//! (`opencode acp`, `agy acp`), plus ACP model discovery and OpenCode MCP server
//! filtering.
//!
//! Each voice brain shares the host's local HTTP `ToolServer` (`voice_tools.rs`),
//! streams delta text into `voice_local::Core`, isolates the agent from owner
//! files and built-in tools, and detects usage limits so `voice_local` can
//! rotate accounts or end cleanly. Nothing of a talk is logged.

use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_agent::acp::wire as acp_wire;
use bastion_agent::codex::wire as codex_wire;
use bastion_agent::tools::Family;
use bastion_core::limits::{HUB_CALL_MAX, PROJECT_CONFIG_FILE_MAX_BYTES, SUBAGENTS_ARG_MAX_BYTES, VOICE_BRAIN_START_WAIT};
use bastion_core::text::head;
use bastion_net::voice_tools::ToolServer;
use serde_json::{Map, Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::{Child, ChildStdin, ChildStdout};
use tokio::sync::mpsc;

use crate::helpers::{Group, blocking, lock, write_atomic};
use crate::voice_local::BrainEvent;

/// The MCP server name passed to Codex and ACP brains (`bastion_voice_<tool>`
/// in OpenCode; `serverName = "bastion_voice"` in Codex elicitations).
pub(crate) const VOICE_MCP_SERVER: &str = "bastion_voice";

/// Env var carrying the bearer token to `codex app-server` (never on argv).
const CODEX_TOKEN_ENV: &str = "BASTION_VOICE_MCP_TOKEN";

/// How many bytes of stderr are kept for crash diagnostics.
const STDERR_TAIL_BYTES: usize = 1_000;

/// One account choice on this host (`"a"` has `config_dir: None`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct AccountChoice {
    pub name: String,
    pub config_dir: Option<PathBuf>,
}

/// One model offered by an ACP agent (`opencode` or `antigravity`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct AcpModel {
    pub id: String,
    pub name: String,
}

/// Configuration to start a warm `codex app-server` voice brain.
#[derive(Clone)]
pub(crate) struct CodexBrainConfig {
    pub program: PathBuf,
    pub rest: Vec<String>,
    pub model: String,
    pub effort: String,
    pub owner_servers: Vec<String>,
    pub accounts: Vec<AccountChoice>,
    pub model_provider: String,
}

/// Configuration to start a warm ACP voice brain (`opencode` or `antigravity`).
#[derive(Clone)]
pub(crate) struct AcpBrainConfig {
    pub program: PathBuf,
    pub rest: Vec<String>,
    pub flavor: String,
    pub model: String,
    pub owner_servers: Vec<String>,
}

// ------------------------------------------------------------------ Codex brain

#[derive(Default)]
struct CodexTurnState {
    next_id: u64,
    pending_start_id: Option<u64>,
    active_turn: Option<String>,
    interrupt_pending: bool,
    last_error_info: String,
    last_limit_window: String,
    last_limit_reset_ms: Option<u64>,
}

/// A warm `codex app-server` process serving one voice talk.
pub(crate) struct CodexBrain {
    child: Child,
    group: Group,
    writer: mpsc::UnboundedSender<Vec<u8>>,
    thread_id: String,
    model: String,
    effort: String,
    state: Arc<Mutex<CodexTurnState>>,
}

impl CodexBrain {
    /// Starts `codex app-server` for `account`, connects it to `server`, and
    /// creates an ephemeral thread with `system` as `baseInstructions`.
    pub(crate) async fn start(
        config: &CodexBrainConfig,
        account: &AccountChoice,
        folder: &Path,
        system: &str,
        server: &ToolServer,
        events: mpsc::UnboundedSender<BrainEvent>,
    ) -> Result<CodexBrain, String> {
        prepare_folder(folder)
            .await
            .map_err(|error| format!("the folder of the brain could not be made: {error}"))?;
        let argv = codex_args(config, &server.url);
        let mut command = tokio::process::Command::new(&config.program);
        command
            .args(&argv)
            .current_dir(folder)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .process_group(0)
            .kill_on_drop(true)
            .env(CODEX_TOKEN_ENV, &server.token);
        match &account.config_dir {
            Some(dir) => {
                command.env("CODEX_HOME", dir);
            }
            None => {
                command.env_remove("CODEX_HOME");
            }
        }
        let mut child = command.spawn().map_err(|error| format!("codex did not start: {error}"))?;
        let mut group = Group::of(&child);
        let (mut stdin, stdout, stderr) = match (child.stdin.take(), child.stdout.take(), child.stderr.take()) {
            (Some(stdin), Some(stdout), Some(stderr)) => (stdin, stdout, stderr),
            _ => {
                group.kill();
                let _ = child.start_kill();
                return Err("codex started with no pipes".to_string());
            }
        };
        let told = spawn_stderr_tail(stderr);
        let mut lines = BufReader::new(stdout).lines();

        let handshake = async {
            write_line(&mut stdin, &codex_wire::initialize(1, bastion_core::BUILD))
                .await
                .map_err(|error| format!("codex initialize failed: {error}"))?;
            let _ = wait_response(&mut lines, 1, "codex", &told).await?;
            write_line(&mut stdin, &codex_wire::initialized())
                .await
                .map_err(|error| format!("codex initialized failed: {error}"))?;

            // `on-request` is required so Codex asks `mcpServer/elicitation/request`
            // for `bastion_voice` instead of failing with "MCP approval unavailable."
            let mut params = json!({
                "cwd": folder.to_string_lossy(),
                "approvalPolicy": "on-request",
                "ephemeral": true,
                "baseInstructions": system,
            });
            if !config.model.is_empty() {
                params["model"] = json!(config.model);
            }
            let thread_req = bastion_agent::rpc::request(bastion_agent::rpc::Dialect::Bare, 2, "thread/start", Some(params));
            write_line(&mut stdin, &thread_req)
                .await
                .map_err(|error| format!("codex thread/start failed: {error}"))?;
            let answer = wait_response(&mut lines, 2, "codex", &told).await?;
            answer
                .pointer("/result/thread/id")
                .and_then(Value::as_str)
                .filter(|id| !id.is_empty())
                .map(str::to_string)
                .ok_or_else(|| "codex thread/start returned no thread id".to_string())
        };

        let thread_id = match tokio::time::timeout(VOICE_BRAIN_START_WAIT, handshake).await {
            Ok(Ok(id)) => id,
            Ok(Err(err)) => {
                group.kill();
                let _ = child.start_kill();
                return Err(err);
            }
            Err(_) => {
                group.kill();
                let _ = child.start_kill();
                return Err("codex did not finish starting in time".to_string());
            }
        };

        let writer = spawn_stdin_writer(stdin);
        let state = Arc::new(Mutex::new(CodexTurnState {
            next_id: 3,
            ..CodexTurnState::default()
        }));
        spawn_codex_reader(lines, writer.clone(), state.clone(), thread_id.clone(), events, told);

        Ok(CodexBrain {
            child,
            group,
            writer,
            thread_id,
            model: config.model.clone(),
            effort: config.effort.clone(),
            state,
        })
    }

    pub(crate) fn say(&mut self, text: &str) {
        let id = {
            let mut st = lock(&self.state);
            let id = st.next_id;
            st.next_id += 1;
            st.pending_start_id = Some(id);
            st.active_turn = None;
            st.interrupt_pending = false;
            st.last_error_info.clear();
            id
        };
        let line = codex_wire::turn_start(id, &self.thread_id, &[codex_wire::Input::Text(text)], &self.model, &self.effort);
        if self.writer.send(line).is_err() {
            tracing::warn!("the codex voice brain stdin writer closed");
        }
    }

    pub(crate) fn interrupt(&mut self) {
        let line = {
            let mut st = lock(&self.state);
            if let Some(turn_id) = st.active_turn.clone() {
                let id = st.next_id;
                st.next_id += 1;
                Some(codex_wire::turn_interrupt(id, &self.thread_id, &turn_id))
            } else {
                if st.pending_start_id.is_some() {
                    st.interrupt_pending = true;
                }
                None
            }
        };
        if let Some(line) = line
            && self.writer.send(line).is_err()
        {
            tracing::warn!("the codex voice brain could not be interrupted");
        }
    }

    pub(crate) fn stop(&mut self) {
        self.group.kill();
        let _ = self.child.start_kill();
    }
}

fn json_string_toml(text: &str) -> String {
    Value::String(text.to_string()).to_string().replace('\u{7f}', "\\u007f")
}

fn codex_args(config: &CodexBrainConfig, mcp_url: &str) -> Vec<String> {
    let mut argv = config.rest.clone();
    argv.push("app-server".to_string());
    for (key, value) in [
        ("notify", "[]"),
        ("features.multi_agent", "false"),
        ("features.apps", "false"),
        ("features.plugins", "false"),
    ] {
        argv.push("-c".to_string());
        argv.push(format!("{key}={value}"));
    }
    for tool in Family::Codex.tools() {
        for (key, value) in tool.off {
            argv.push("-c".to_string());
            argv.push(format!("{key}={value}"));
        }
    }
    for name in &config.owner_servers {
        if codex_wire::server_name_ok(name) && name != VOICE_MCP_SERVER {
            argv.push("-c".to_string());
            argv.push(format!("mcp_servers.{name}.enabled=false"));
        }
    }
    argv.push("-c".to_string());
    argv.push(format!("mcp_servers.{VOICE_MCP_SERVER}.url={}", json_string_toml(mcp_url)));
    argv.push("-c".to_string());
    argv.push(format!(
        "mcp_servers.{VOICE_MCP_SERVER}.bearer_token_env_var={}",
        json_string_toml(CODEX_TOKEN_ENV)
    ));
    argv.push("-c".to_string());
    argv.push(format!(
        "mcp_servers.{VOICE_MCP_SERVER}.tool_timeout_sec={}",
        HUB_CALL_MAX.as_secs()
    ));
    if !config.model_provider.is_empty() {
        argv.push("-c".to_string());
        argv.push(format!("model_provider={}", json_string_toml(&config.model_provider)));
    }
    argv
}

fn spawn_codex_reader(
    mut lines: tokio::io::Lines<BufReader<ChildStdout>>,
    writer: mpsc::UnboundedSender<Vec<u8>>,
    state: Arc<Mutex<CodexTurnState>>,
    thread_id: String,
    events: mpsc::UnboundedSender<BrainEvent>,
    told: Arc<Mutex<String>>,
) {
    tokio::spawn(async move {
        loop {
            match lines.next_line().await {
                Ok(Some(line)) => {
                    let Ok(msg) = serde_json::from_str::<Value>(&line) else {
                        continue;
                    };
                    if let Some(event) = handle_codex_message(&msg, &writer, &state, &thread_id)
                        && events.send(event).is_err()
                    {
                        return;
                    }
                }
                Ok(None) | Err(_) => {
                    let tail = last_stderr_line(&told);
                    let _ = events.send(BrainEvent::Lost(format!("codex ended: {}", head(&tail, 200))));
                    return;
                }
            }
        }
    });
}

fn handle_codex_message(
    msg: &Value,
    writer: &mpsc::UnboundedSender<Vec<u8>>,
    state: &Arc<Mutex<CodexTurnState>>,
    thread_id: &str,
) -> Option<BrainEvent> {
    let id = msg.get("id");
    let method = msg.get("method").and_then(Value::as_str);

    // Agent request (has both `id` and `method`).
    if let (Some(req_id), Some(method)) = (id, method) {
        let params = msg.get("params").unwrap_or(&Value::Null);
        let reply = if method == "mcpServer/elicitation/request"
            && params.get("serverName").and_then(Value::as_str) == Some(VOICE_MCP_SERVER)
            && params.get("mode").and_then(Value::as_str) == Some("form")
            && params.pointer("/_meta/codex_approval_kind").and_then(Value::as_str) == Some("mcp_tool_call")
        {
            bastion_agent::rpc::result(
                bastion_agent::rpc::Dialect::Bare,
                req_id,
                json!({"action": "accept", "content": {}}),
            )
        } else if matches!(method, "item/commandExecution/requestApproval" | "item/fileChange/requestApproval") {
            bastion_agent::rpc::result(bastion_agent::rpc::Dialect::Bare, req_id, json!({"decision": "decline"}))
        } else {
            codex_wire::not_supported(req_id)
        };
        let _ = writer.send(reply);
        return None;
    }

    // Response to our request (has `id`, no `method`).
    if let Some(resp_id) = id.and_then(Value::as_u64) {
        let mut st = lock(state);
        if st.pending_start_id != Some(resp_id) {
            return None;
        }
        if let Some(error) = msg.get("error") {
            st.pending_start_id = None;
            st.active_turn = None;
            st.interrupt_pending = false;
            let msg_text = error.get("message").and_then(Value::as_str).unwrap_or("turn/start failed");
            let info = error.get("codexErrorInfo").and_then(Value::as_str).unwrap_or("");
            let last_info = std::mem::take(&mut st.last_error_info);
            let window = std::mem::take(&mut st.last_limit_window);
            let resets = st.last_limit_reset_ms.take();
            if is_codex_limit(info, &last_info, msg_text) {
                return Some(BrainEvent::Limited {
                    cause: msg_text.to_string(),
                    window,
                    resets_at_ms: resets,
                });
            }
            return Some(BrainEvent::End { error: true });
        }
        if let Some(turn_id) = msg.pointer("/result/turn/id").and_then(Value::as_str)
            && !turn_id.is_empty()
        {
            st.active_turn = Some(turn_id.to_string());
            if std::mem::take(&mut st.interrupt_pending) {
                let int_id = st.next_id;
                st.next_id += 1;
                let line = codex_wire::turn_interrupt(int_id, thread_id, turn_id);
                drop(st);
                let _ = writer.send(line);
            }
        }
        return None;
    }

    // Notification (`method` only).
    let method = method?;
    let params = msg.get("params").unwrap_or(&Value::Null);
    match method {
        "turn/started" => {
            if let Some(turn_id) = params.pointer("/turn/id").and_then(Value::as_str)
                && !turn_id.is_empty()
            {
                let interrupt_line = {
                    let mut st = lock(state);
                    if st.active_turn.is_none() {
                        st.active_turn = Some(turn_id.to_string());
                    }
                    if std::mem::take(&mut st.interrupt_pending) {
                        let int_id = st.next_id;
                        st.next_id += 1;
                        Some(codex_wire::turn_interrupt(int_id, thread_id, turn_id))
                    } else {
                        None
                    }
                };
                if let Some(line) = interrupt_line {
                    let _ = writer.send(line);
                }
            }
            None
        }
        "item/agentMessage/delta" => {
            let delta = params.get("delta").and_then(Value::as_str)?;
            Some(BrainEvent::Text(delta.to_string()))
        }
        "account/rateLimits/updated" => {
            let limits = params.get("rateLimits").unwrap_or(&Value::Null);
            let limit_id = limits.get("limitId").and_then(Value::as_str).unwrap_or("codex");
            let reached = !limits.get("rateLimitReachedType").map(Value::is_null).unwrap_or(true)
                || limits.get("spendControlReached").and_then(Value::as_bool).unwrap_or(false);
            let mut st = lock(state);
            for slot in ["primary", "secondary"] {
                let Some(window) = limits.get(slot).filter(|value| value.is_object()) else {
                    continue;
                };
                let used = window.get("usedPercent").and_then(Value::as_f64);
                if used.is_some_and(|percent| percent >= 100.0) || (reached && slot == "primary") {
                    let mut id = format!("{limit_id}:{slot}");
                    if let Some(duration) = window.get("windowDurationMins").and_then(Value::as_u64) {
                        id.push_str(&format!(":{duration}"));
                    }
                    st.last_limit_window = id;
                    st.last_limit_reset_ms = window
                        .get("resetsAt")
                        .and_then(Value::as_u64)
                        .map(|seconds| seconds.saturating_mul(1_000));
                    break;
                }
            }
            None
        }
        "error" => {
            let will_retry = params.get("willRetry").and_then(Value::as_bool).unwrap_or(false);
            if !will_retry {
                let info = params.pointer("/error/codexErrorInfo").and_then(Value::as_str).unwrap_or("");
                if !info.is_empty() {
                    let mut st = lock(state);
                    if st.last_error_info != "usageLimitExceeded" {
                        st.last_error_info = info.to_string();
                    }
                }
            }
            None
        }
        "turn/completed" => {
            let (last_info, window, resets) = {
                let mut st = lock(state);
                st.pending_start_id = None;
                st.active_turn = None;
                st.interrupt_pending = false;
                (
                    std::mem::take(&mut st.last_error_info),
                    std::mem::take(&mut st.last_limit_window),
                    st.last_limit_reset_ms.take(),
                )
            };
            let turn = params.get("turn").unwrap_or(&Value::Null);
            let status = turn.get("status").and_then(Value::as_str).unwrap_or("");
            if status == "failed" {
                let error = turn.get("error").unwrap_or(&Value::Null);
                let err_msg = error.get("message").and_then(Value::as_str).unwrap_or("turn failed");
                let err_info = error.get("codexErrorInfo").and_then(Value::as_str).unwrap_or("");
                if is_codex_limit(err_info, &last_info, err_msg) {
                    return Some(BrainEvent::Limited {
                        cause: err_msg.to_string(),
                        window,
                        resets_at_ms: resets,
                    });
                }
                return Some(BrainEvent::End { error: true });
            }
            Some(BrainEvent::End { error: false })
        }
        _ => None,
    }
}

fn is_codex_limit(error_info: &str, last_error_info: &str, message: &str) -> bool {
    if ["contextWindowExceeded", "rateLimitExceeded", "sessionBudgetExceeded"].contains(&error_info) {
        return false;
    }
    let lower = message.to_lowercase();
    error_info == "usageLimitExceeded"
        || last_error_info == "usageLimitExceeded"
        || lower.contains("usage limit")
        || lower.contains("5-hour limit")
}

// ------------------------------------------------------------------ ACP brain

struct AcpTurnState {
    next_id: u64,
    active_prompt_id: Option<u64>,
}

/// A warm ACP process (`opencode acp` or `agy acp`) serving one voice talk.
pub(crate) struct AcpBrain {
    child: Child,
    group: Group,
    writer: mpsc::UnboundedSender<Vec<u8>>,
    session_id: String,
    flavor: String,
    system: String,
    first_turn: bool,
    state: Arc<Mutex<AcpTurnState>>,
}

impl AcpBrain {
    /// Starts an ACP brain, connects it to `server`, selects `config.model`,
    /// sets the lowest available `thought_level`, and leaves it warm.
    pub(crate) async fn start(
        config: &AcpBrainConfig,
        folder: &Path,
        system: &str,
        server: &ToolServer,
        events: mpsc::UnboundedSender<BrainEvent>,
    ) -> Result<AcpBrain, String> {
        let system_file = folder.join("system.txt");
        let folder_buf = folder.to_path_buf();
        let sys_file_buf = system_file.clone();
        let sys_bytes = system.as_bytes().to_vec();
        blocking(move || {
            std::fs::DirBuilder::new()
                .recursive(true)
                .mode(0o700)
                .create(&folder_buf)
                .and_then(|()| write_atomic(&sys_file_buf, 0o600, &sys_bytes))
                .map_err(|error| bastion_core::EngineError::internal("the setup of the ACP brain", error))
        })
        .await
        .map_err(|error| format!("the setup of the ACP brain could not be written: {}", error.message))?;

        let mut command = acp_command(
            &config.program,
            &config.rest,
            &config.flavor,
            folder,
            Some(&system_file.to_string_lossy()),
            Some(system),
            &config.owner_servers,
        );
        let mut child = command
            .spawn()
            .map_err(|error| format!("{} did not start: {error}", config.flavor))?;
        let mut group = Group::of(&child);
        let (mut stdin, stdout, stderr) = match (child.stdin.take(), child.stdout.take(), child.stderr.take()) {
            (Some(stdin), Some(stdout), Some(stderr)) => (stdin, stdout, stderr),
            _ => {
                group.kill();
                let _ = child.start_kill();
                return Err(format!("{} started with no pipes", config.flavor));
            }
        };
        let told = spawn_stderr_tail(stderr);
        let mut lines = BufReader::new(stdout).lines();

        let handshake = async {
            write_line(&mut stdin, &acp_wire::initialize(1, bastion_core::BUILD))
                .await
                .map_err(|error| format!("ACP initialize failed: {error}"))?;
            let _ = wait_response(&mut lines, 1, &config.flavor, &told).await?;

            let mcp_server = json!({
                "type": "http",
                "name": VOICE_MCP_SERVER,
                "url": server.url,
                "headers": [{"name": "Authorization", "value": format!("Bearer {}", server.token)}],
            });
            let folder_str = folder.to_string_lossy().into_owned();
            write_line(&mut stdin, &acp_wire::session_new(2, &folder_str, &[mcp_server]))
                .await
                .map_err(|error| format!("ACP session/new failed: {error}"))?;
            let created = wait_response(&mut lines, 2, &config.flavor, &told).await?;
            let session_id = created
                .pointer("/result/sessionId")
                .and_then(Value::as_str)
                .filter(|id| !id.is_empty())
                .map(str::to_string)
                .ok_or_else(|| "ACP session/new returned no sessionId".to_string())?;
            let mut options = created.pointer("/result/configOptions").cloned().unwrap_or(Value::Null);
            let mut next_id = 3u64;

            if !config.model.is_empty()
                && let Some(model_opt) = acp_wire::config_option(&options, "model")
                && model_opt.current != config.model
            {
                let req_id = next_id;
                next_id += 1;
                write_line(
                    &mut stdin,
                    &acp_wire::set_config_option(req_id, &session_id, &model_opt.id, &config.model),
                )
                .await
                .map_err(|error| format!("ACP set model failed: {error}"))?;
                let answer = wait_response(&mut lines, req_id, &config.flavor, &told).await?;
                if let Some(updated) = answer.pointer("/result/configOptions") {
                    options = updated.clone();
                }
            }

            if let Some(effort_opt) = acp_wire::config_option(&options, "thought_level")
                && let Some(low) = pick_low_effort(&effort_opt.values)
                && effort_opt.current != low
            {
                let req_id = next_id;
                next_id += 1;
                if write_line(&mut stdin, &acp_wire::set_config_option(req_id, &session_id, &effort_opt.id, low))
                    .await
                    .is_ok()
                {
                    let _ = wait_response(&mut lines, req_id, &config.flavor, &told).await;
                }
            }

            Ok::<(String, u64), String>((session_id, next_id))
        };

        let (session_id, next_id) = match tokio::time::timeout(VOICE_BRAIN_START_WAIT, handshake).await {
            Ok(Ok(pair)) => pair,
            Ok(Err(err)) => {
                group.kill();
                let _ = child.start_kill();
                return Err(err);
            }
            Err(_) => {
                group.kill();
                let _ = child.start_kill();
                return Err(format!("{} did not finish starting in time", config.flavor));
            }
        };

        let writer = spawn_stdin_writer(stdin);
        let state = Arc::new(Mutex::new(AcpTurnState {
            next_id,
            active_prompt_id: None,
        }));
        spawn_acp_reader(lines, writer.clone(), state.clone(), events, told, config.flavor.clone());

        Ok(AcpBrain {
            child,
            group,
            writer,
            session_id,
            flavor: config.flavor.clone(),
            system: system.to_string(),
            first_turn: true,
            state,
        })
    }

    pub(crate) fn say(&mut self, text: &str) {
        let id = {
            let mut st = lock(&self.state);
            let id = st.next_id;
            st.next_id += 1;
            st.active_prompt_id = Some(id);
            id
        };
        let mut blocks = Vec::new();
        let inst;
        if self.flavor != "opencode" && self.first_turn {
            self.first_turn = false;
            inst = acp_wire::instruction_text(&self.system);
            blocks.push(acp_wire::Block::Text(&inst));
        }
        blocks.push(acp_wire::Block::Text(text));
        let line = acp_wire::session_prompt(id, &self.session_id, &blocks);
        if self.writer.send(line).is_err() {
            tracing::warn!("the ACP voice brain stdin writer closed");
        }
    }

    pub(crate) fn interrupt(&mut self) {
        let line = acp_wire::session_cancel(&self.session_id);
        if self.writer.send(line).is_err() {
            tracing::warn!("the ACP voice brain could not be interrupted");
        }
    }

    pub(crate) fn stop(&mut self) {
        self.group.kill();
        let _ = self.child.start_kill();
    }
}

/// Probes an ACP binary (`opencode` or `antigravity`) for its selectable models.
pub(crate) async fn probe_acp_models(
    program: &Path,
    rest: &[String],
    flavor: &str,
    cwd: &Path,
    owner_servers: &[String],
    wait: Duration,
) -> Result<Vec<AcpModel>, String> {
    let cwd_buf = cwd.to_path_buf();
    blocking(move || {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&cwd_buf)
            .map_err(|error| bastion_core::EngineError::internal("the ACP probe folder", error))
    })
    .await
    .map_err(|error| format!("the probe folder could not be made: {}", error.message))?;

    let mut command = acp_command(program, rest, flavor, cwd, None, None, owner_servers);
    let mut child = command.spawn().map_err(|error| format!("{flavor} did not start: {error}"))?;
    let mut group = Group::of(&child);
    let (mut stdin, stdout, stderr) = match (child.stdin.take(), child.stdout.take(), child.stderr.take()) {
        (Some(stdin), Some(stdout), Some(stderr)) => (stdin, stdout, stderr),
        _ => {
            group.kill();
            let _ = child.start_kill();
            return Err(format!("{flavor} started with no pipes"));
        }
    };
    let told = spawn_stderr_tail(stderr);
    let mut lines = BufReader::new(stdout).lines();

    let probe = async {
        write_line(&mut stdin, &acp_wire::initialize(1, bastion_core::BUILD))
            .await
            .map_err(|error| format!("{flavor} initialize failed: {error}"))?;
        let _ = wait_response(&mut lines, 1, flavor, &told).await?;
        let cwd_str = cwd.to_string_lossy().into_owned();
        write_line(&mut stdin, &acp_wire::session_new(2, &cwd_str, &[]))
            .await
            .map_err(|error| format!("{flavor} session/new failed: {error}"))?;
        let created = wait_response(&mut lines, 2, flavor, &told).await?;
        let options = created.pointer("/result/configOptions").unwrap_or(&Value::Null);
        let list = acp_wire::config_models(options);
        Ok::<Vec<AcpModel>, String>(list.models.into_iter().map(|m| AcpModel { id: m.id, name: m.name }).collect())
    };

    let result = tokio::time::timeout(wait, probe)
        .await
        .map_err(|_| format!("{flavor} model probe timed out"))
        .and_then(|res| res);
    group.kill();
    let _ = child.start_kill();
    result
}

/// Best-effort reads owner-configured MCP server names from
/// `<home>/.config/opencode/opencode.json` so OpenCode voice sessions can turn
/// them off without launching `opencode debug config`. Blocking.
pub(crate) fn opencode_owner_servers(home: &Path) -> Vec<String> {
    let path = home.join(".config/opencode/opencode.json");
    let Ok(meta) = std::fs::symlink_metadata(&path) else {
        return Vec::new();
    };
    if !meta.is_file() || meta.len() > PROJECT_CONFIG_FILE_MAX_BYTES {
        return Vec::new();
    }
    let Ok(bytes) = std::fs::read(&path) else {
        return Vec::new();
    };
    let Ok(value) = serde_json::from_slice::<Value>(&bytes) else {
        return Vec::new();
    };
    value
        .get("mcp")
        .and_then(Value::as_object)
        .map(|mcp| mcp.keys().cloned().collect())
        .unwrap_or_default()
}

/// Builds `OPENCODE_CONFIG_CONTENT` for a voice session (or probe when
/// `system_file` / `system` are `None`). Keeps within `SUBAGENTS_ARG_MAX_BYTES`.
pub(crate) fn opencode_voice_config(system_file: Option<&str>, system: Option<&str>, owner_servers: &[String]) -> String {
    let mut permission = Map::new();
    for tool in Family::OpenCode.builtins() {
        permission.insert((*tool).to_string(), json!("deny"));
    }
    let mut mcp = Map::new();
    for name in owner_servers {
        if name != VOICE_MCP_SERVER {
            mcp.insert(name.clone(), json!({"enabled": false}));
        }
    }

    let make_agent = |prompt: Option<&str>| {
        let mut agent = Map::new();
        for name in ["build", "plan"] {
            let mut entry = Map::new();
            if let Some(text) = prompt {
                entry.insert("prompt".to_string(), json!(text));
            }
            entry.insert("permission".to_string(), Value::Object(permission.clone()));
            agent.insert(name.to_string(), Value::Object(entry));
        }
        agent
    };

    let build_json = |prompt: Option<&str>| {
        let mut root = Map::new();
        root.insert("$schema".to_string(), json!("https://opencode.ai/config.json"));
        if let Some(file) = system_file {
            root.insert("instructions".to_string(), json!([file]));
        }
        root.insert("agent".to_string(), Value::Object(make_agent(prompt)));
        root.insert("mcp".to_string(), Value::Object(mcp.clone()));
        root.insert("permission".to_string(), Value::Object(permission.clone()));
        Value::Object(root).to_string()
    };

    if let Some(text) = system {
        let with_prompt = build_json(Some(text));
        if acp_wire::CONFIG_VARIABLE.len() + 1 + with_prompt.len() <= SUBAGENTS_ARG_MAX_BYTES {
            return with_prompt;
        }
    }
    build_json(None)
}

fn acp_command(
    program: &Path,
    rest: &[String],
    flavor: &str,
    cwd: &Path,
    system_file: Option<&str>,
    system: Option<&str>,
    owner_servers: &[String],
) -> tokio::process::Command {
    let mut command = tokio::process::Command::new(program);
    command.args(rest);
    if flavor == "opencode" {
        command.arg("--pure").arg("--cwd").arg(cwd);
        for (name, _) in std::env::vars_os() {
            if name.to_string_lossy().starts_with("OPENCODE_") {
                command.env_remove(&name);
            }
        }
        command.env(acp_wire::CONFIG_VARIABLE, opencode_voice_config(system_file, system, owner_servers));
    }
    command
        .current_dir(cwd)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .kill_on_drop(true);
    command
}

fn pick_low_effort(values: &[(String, String)]) -> Option<&str> {
    for wanted in ["none", "minimal", "low"] {
        if let Some((value, _)) = values.iter().find(|(v, _)| v == wanted) {
            return Some(value.as_str());
        }
    }
    values.first().map(|(v, _)| v.as_str())
}

fn spawn_acp_reader(
    mut lines: tokio::io::Lines<BufReader<ChildStdout>>,
    writer: mpsc::UnboundedSender<Vec<u8>>,
    state: Arc<Mutex<AcpTurnState>>,
    events: mpsc::UnboundedSender<BrainEvent>,
    told: Arc<Mutex<String>>,
    flavor: String,
) {
    tokio::spawn(async move {
        loop {
            match lines.next_line().await {
                Ok(Some(line)) => {
                    let Ok(msg) = serde_json::from_str::<Value>(&line) else {
                        continue;
                    };
                    if let Some(event) = handle_acp_message(&msg, &writer, &state)
                        && events.send(event).is_err()
                    {
                        return;
                    }
                }
                Ok(None) | Err(_) => {
                    let tail = last_stderr_line(&told);
                    let _ = events.send(BrainEvent::Lost(format!("{flavor} ended: {}", head(&tail, 200))));
                    return;
                }
            }
        }
    });
}

fn handle_acp_message(msg: &Value, writer: &mpsc::UnboundedSender<Vec<u8>>, state: &Arc<Mutex<AcpTurnState>>) -> Option<BrainEvent> {
    let id = msg.get("id");
    let method = msg.get("method").and_then(Value::as_str);

    // Agent request (`id` and `method`).
    if let (Some(req_id), Some(method)) = (id, method) {
        let params = msg.get("params").unwrap_or(&Value::Null);
        let reply = if method == "session/request_permission" {
            let name = params
                .pointer("/toolCall/title")
                .and_then(Value::as_str)
                .or_else(|| params.pointer("/toolCall/name").and_then(Value::as_str))
                .unwrap_or("");
            let is_voice_tool =
                name.starts_with(&format!("{VOICE_MCP_SERVER}_")) || name.starts_with(&format!("mcp__{VOICE_MCP_SERVER}__"));
            let option_id = if is_voice_tool {
                params.get("options").and_then(Value::as_array).and_then(|opts| {
                    opts.iter()
                        .find(|opt| opt.get("kind").and_then(Value::as_str) == Some("allow_once"))
                        .or_else(|| {
                            opts.iter()
                                .find(|opt| opt.get("kind").and_then(Value::as_str) == Some("allow_always"))
                        })
                        .and_then(|opt| opt.get("optionId").and_then(Value::as_str))
                })
            } else {
                None
            };
            match option_id {
                Some(oid) => acp_wire::permission_selected(req_id, oid),
                None => acp_wire::permission_cancelled(req_id),
            }
        } else {
            acp_wire::not_supported(req_id)
        };
        let _ = writer.send(reply);
        return None;
    }

    // Response to `session/prompt`.
    if let Some(resp_id) = id.and_then(Value::as_u64) {
        let matches_prompt = {
            let mut st = lock(state);
            if st.active_prompt_id == Some(resp_id) {
                st.active_prompt_id = None;
                true
            } else {
                false
            }
        };
        if !matches_prompt {
            return None;
        }
        if let Some(error) = msg.get("error") {
            let err_msg = error
                .pointer("/data/error")
                .and_then(Value::as_str)
                .or_else(|| error.get("message").and_then(Value::as_str))
                .unwrap_or("ACP session/prompt failed");
            if is_acp_limit(err_msg) {
                return Some(BrainEvent::Limited {
                    cause: err_msg.to_string(),
                    window: String::new(),
                    resets_at_ms: None,
                });
            }
            return Some(BrainEvent::End { error: true });
        }
        return Some(BrainEvent::End { error: false });
    }

    // Notification (`method == "session/update"`).
    if method == Some("session/update") {
        let update = msg.pointer("/params/update")?;
        if update.get("sessionUpdate").and_then(Value::as_str) == Some("agent_message_chunk")
            && update.pointer("/content/type").and_then(Value::as_str) == Some("text")
        {
            let text = update.pointer("/content/text").and_then(Value::as_str)?;
            return Some(BrainEvent::Text(text.to_string()));
        }
    }
    None
}

fn is_acp_limit(message: &str) -> bool {
    let lower = message.to_lowercase();
    !lower.contains("context")
        && (lower.contains("usage limit") || lower.contains("rate limit") || lower.contains("hit your") || lower.contains("quota"))
}

// ------------------------------------------------------------------ shared I/O

async fn prepare_folder(folder: &Path) -> Result<(), String> {
    let buf = folder.to_path_buf();
    blocking(move || {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&buf)
            .map_err(|error| bastion_core::EngineError::internal("the brain folder", error))
    })
    .await
    .map_err(|error| error.message)
}

async fn write_line(stdin: &mut ChildStdin, bytes: &[u8]) -> std::io::Result<()> {
    stdin.write_all(bytes).await?;
    if !bytes.ends_with(b"\n") {
        stdin.write_all(b"\n").await?;
    }
    stdin.flush().await
}

async fn wait_response(
    lines: &mut tokio::io::Lines<BufReader<ChildStdout>>,
    expected_id: u64,
    name: &str,
    told: &Arc<Mutex<String>>,
) -> Result<Value, String> {
    loop {
        match lines.next_line().await {
            Ok(Some(line)) => {
                let Ok(value) = serde_json::from_str::<Value>(&line) else {
                    continue;
                };
                if value.get("id").and_then(Value::as_u64) == Some(expected_id) && value.get("method").is_none() {
                    if let Some(error) = value.get("error") {
                        let msg = error.get("message").and_then(Value::as_str).unwrap_or("request failed");
                        return Err(format!("{name}: {msg}"));
                    }
                    return Ok(value);
                }
            }
            Ok(None) => {
                let tail = last_stderr_line(told);
                return Err(match tail.is_empty() {
                    true => format!("{name} closed before answering"),
                    false => format!("{name} closed before answering: {}", head(&tail, 200)),
                });
            }
            Err(error) => return Err(format!("{name} stdout error: {error}")),
        }
    }
}

fn spawn_stdin_writer(mut stdin: ChildStdin) -> mpsc::UnboundedSender<Vec<u8>> {
    let (tx, mut rx) = mpsc::unbounded_channel::<Vec<u8>>();
    tokio::spawn(async move {
        while let Some(bytes) = rx.recv().await {
            if write_line(&mut stdin, &bytes).await.is_err() {
                return;
            }
        }
    });
    tx
}

fn spawn_stderr_tail(stderr: tokio::process::ChildStderr) -> Arc<Mutex<String>> {
    let told = Arc::new(Mutex::new(String::new()));
    let kept = told.clone();
    tokio::spawn(async move {
        let mut lines = BufReader::new(stderr).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            let mut kept = lock(&kept);
            kept.push_str(&line);
            kept.push('\n');
            let cut = kept.len().saturating_sub(STDERR_TAIL_BYTES);
            if cut > 0 {
                let at = kept.ceil_char_boundary(cut);
                kept.drain(..at);
            }
        }
    });
    told
}

fn last_stderr_line(told: &Arc<Mutex<String>>) -> String {
    lock(told).trim().lines().last().unwrap_or("").to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_net::voice_tools::{self, ToolSpec};
    use std::os::unix::fs::PermissionsExt;

    fn py_script(dir: &Path, name: &str, body: &str) -> PathBuf {
        let path = dir.join(name);
        std::fs::write(&path, format!("#!/usr/bin/python3\n{body}\n")).expect("write script");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("chmod");
        path
    }

    fn test_tools() -> Vec<ToolSpec> {
        vec![ToolSpec {
            name: "save_idea".into(),
            description: "Saves an idea.".into(),
            input_schema: json!({"type": "object", "properties": {"title": {"type": "string"}}, "required": ["title"]}),
        }]
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_codex_brain_handshake_tool_call_and_elicitation_guard() {
        let dir = tempfile::tempdir().expect("temp dir");
        let codex_home = dir.path().join("codex-b");
        std::fs::create_dir_all(&codex_home).expect("codex home");
        let seen_file = dir.path().join("seen.json");
        let script = py_script(
            dir.path(),
            "fake-codex",
            r#"import json, os, sys, urllib.request
argv = sys.argv[1:]
token = os.environ.get("BASTION_VOICE_MCP_TOKEN", "")
assert token and all(token not in a for a in argv), f"token check failed: {argv}"
mcp_url = ""
for a in argv:
    if a.startswith("mcp_servers.bastion_voice.url="):
        mcp_url = json.loads(a.split("=", 1)[1])
assert mcp_url, f"missing url in {argv}"
seen = {"codex_home": os.environ.get("CODEX_HOME", ""), "argv": argv, "declined": False, "accepted": False, "tool_out": ""}
def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()
for line in sys.stdin:
    msg = json.loads(line)
    m = msg.get("method")
    if m == "initialize":
        send({"method": "remoteControl/status/changed", "params": {"status": "disabled"}})
        send({"id": msg["id"], "result": {"userAgent": "fake"}})
    elif m == "thread/start":
        p = msg["params"]
        assert p.get("ephemeral") is True and p.get("approvalPolicy") == "on-request"
        seen["baseInstructions"] = p.get("baseInstructions", "")
        send({"id": msg["id"], "result": {"thread": {"id": "th-1"}}})
    elif m == "turn/start":
        send({"id": msg["id"], "result": {"turn": {"id": "tu-1"}}})
        send({"id": 901, "method": "item/commandExecution/requestApproval", "params": {"itemId": "c1"}})
        r1 = json.loads(sys.stdin.readline())
        seen["declined"] = r1.get("result", {}).get("decision") == "decline"
        send({"id": 902, "method": "mcpServer/elicitation/request", "params": {
            "serverName": "bastion_voice", "mode": "form",
            "_meta": {"codex_approval_kind": "mcp_tool_call"}
        }})
        r2 = json.loads(sys.stdin.readline())
        seen["accepted"] = r2.get("result", {}).get("action") == "accept"
        req = urllib.request.Request(
            mcp_url,
            data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "save_idea", "arguments": {"title": "Voice brain"}}}).encode(),
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            tool_resp = json.loads(resp.read().decode())
            seen["tool_out"] = tool_resp["result"]["content"][0]["text"]
        with open(os.environ["SEEN_FILE"], "w") as f:
            json.dump(seen, f)
        send({"method": "item/agentMessage/delta", "params": {"threadId": "th-1", "delta": "Saved it."}})
        send({"method": "turn/completed", "params": {"threadId": "th-1", "turn": {"id": "tu-1", "status": "completed"}}})
"#,
        );
        // Pass SEEN_FILE via a tiny wrapper so CodexBrain starts cleanly without touching global env.
        let wrapper = dir.path().join("codex-wrap");
        std::fs::write(
            &wrapper,
            format!(
                "#!/bin/sh\nexport SEEN_FILE=\"{}\"\nexec \"{}\" \"$@\"\n",
                seen_file.display(),
                script.display()
            ),
        )
        .expect("wrapper");
        std::fs::set_permissions(&wrapper, std::fs::Permissions::from_mode(0o755)).expect("chmod");

        let (server, mut calls) = voice_tools::serve(test_tools()).await.expect("tool server");
        let tool_task = tokio::spawn(async move {
            let call = calls.recv().await.expect("tool call");
            assert_eq!(call.name, "save_idea");
            assert_eq!(call.arguments["title"], "Voice brain");
            let _ = call.answer.send(("Saved!".into(), false));
        });

        let (tx, mut rx) = mpsc::unbounded_channel();
        let config = CodexBrainConfig {
            program: wrapper,
            rest: vec![],
            model: "gpt-5.6-luna".into(),
            effort: "low".into(),
            owner_servers: vec!["personal_mcp".into(), "bad name!".into()],
            accounts: vec![AccountChoice {
                name: "b".into(),
                config_dir: Some(codex_home.clone()),
            }],
            model_provider: String::new(),
        };
        let mut brain = CodexBrain::start(
            &config,
            &config.accounts[0],
            &dir.path().join("run"),
            "Voice system prompt.",
            &server,
            tx,
        )
        .await
        .expect("codex starts");

        brain.say("Save an idea.");
        let mut text = String::new();
        let mut ended = false;
        while let Some(ev) = tokio::time::timeout(Duration::from_secs(5), rx.recv())
            .await
            .expect("event in time")
        {
            match ev {
                BrainEvent::Text(delta) => text.push_str(&delta),
                BrainEvent::End { error } => {
                    assert!(!error);
                    ended = true;
                    break;
                }
                other => panic!("unexpected event: {other:?}"),
            }
        }
        assert!(ended);
        assert_eq!(text, "Saved it.");
        tool_task.await.expect("tool answered");
        brain.stop();

        let seen: Value = serde_json::from_str(&std::fs::read_to_string(&seen_file).expect("seen")).expect("json");
        assert_eq!(seen["codex_home"], codex_home.to_string_lossy().as_ref());
        assert_eq!(seen["baseInstructions"], "Voice system prompt.");
        assert_eq!(seen["declined"], true);
        assert_eq!(seen["accepted"], true);
        assert_eq!(seen["tool_out"], "Saved!");
        let argv_str = seen["argv"].to_string();
        assert!(argv_str.contains("mcp_servers.personal_mcp.enabled=false"));
        assert!(!argv_str.contains("bad name!"));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_codex_brain_interrupt_and_limit_detection() {
        let dir = tempfile::tempdir().expect("temp dir");
        let log_file = dir.path().join("events.log");
        let script = py_script(
            dir.path(),
            "fake-codex-int",
            r#"import json, os, sys
def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()
turn_num = 0
for line in sys.stdin:
    msg = json.loads(line)
    m = msg.get("method")
    if m == "initialize":
        send({"id": msg["id"], "result": {}})
    elif m == "thread/start":
        send({"id": msg["id"], "result": {"thread": {"id": "th-1"}}})
    elif m == "turn/start":
        turn_num += 1
        if turn_num == 1:
            # Send turn/started before turn/start response to exercise early interrupt_pending.
            send({"method": "turn/started", "params": {"threadId": "th-1", "turn": {"id": "tu-1"}}})
        else:
            send({"id": msg["id"], "result": {"turn": {"id": "tu-2"}}})
            send({"method": "account/rateLimits/updated", "params": {"rateLimits": {
                "limitId": "codex",
                "primary": {"usedPercent": 100.0, "windowDurationMins": 300, "resetsAt": 2000000}
            }}})
            send({"method": "turn/completed", "params": {"threadId": "th-1", "turn": {
                "id": "tu-2", "status": "failed",
                "error": {"message": "You've hit your usage limit.", "codexErrorInfo": "usageLimitExceeded"}
            }}})
    elif m == "turn/interrupt":
        with open(os.environ["LOG_FILE"], "a") as f:
            f.write(msg["params"]["turnId"] + "\n")
        send({"id": msg["id"], "result": {}})
        send({"method": "turn/completed", "params": {"threadId": "th-1", "turn": {"id": "tu-1", "status": "interrupted"}}})
"#,
        );
        let wrapper = dir.path().join("codex-wrap");
        std::fs::write(
            &wrapper,
            format!(
                "#!/bin/sh\nexport LOG_FILE=\"{}\"\nexec \"{}\" \"$@\"\n",
                log_file.display(),
                script.display()
            ),
        )
        .expect("wrapper");
        std::fs::set_permissions(&wrapper, std::fs::Permissions::from_mode(0o755)).expect("chmod");

        let (server, _calls) = voice_tools::serve(test_tools()).await.expect("server");
        let (tx, mut rx) = mpsc::unbounded_channel();
        let config = CodexBrainConfig {
            program: wrapper,
            rest: vec![],
            model: "gpt-5.6-luna".into(),
            effort: "low".into(),
            owner_servers: vec![],
            accounts: vec![AccountChoice {
                name: "a".into(),
                config_dir: None,
            }],
            model_provider: String::new(),
        };
        let mut brain = CodexBrain::start(&config, &config.accounts[0], &dir.path().join("run"), "sys", &server, tx)
            .await
            .expect("started");

        // Turn 1: interrupt immediately before turn/start response arrives.
        brain.say("Wait...");
        brain.interrupt();
        let ev = tokio::time::timeout(Duration::from_secs(5), rx.recv())
            .await
            .expect("time")
            .expect("ev");
        assert!(matches!(ev, BrainEvent::End { error: false }));
        assert_eq!(std::fs::read_to_string(&log_file).expect("log").trim(), "tu-1");

        // Turn 2: hit usage limit.
        brain.say("Next");
        let ev = tokio::time::timeout(Duration::from_secs(5), rx.recv())
            .await
            .expect("time")
            .expect("ev");
        match ev {
            BrainEvent::Limited {
                cause,
                window,
                resets_at_ms,
            } => {
                assert!(cause.contains("usage limit"));
                assert_eq!(window, "codex:primary:300");
                assert_eq!(resets_at_ms, Some(2_000_000_000));
            }
            other => panic!("expected Limited, got {other:?}"),
        }
        brain.stop();
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_acp_brain_opencode_config_tool_call_and_permission_guard() {
        let dir = tempfile::tempdir().expect("temp dir");
        let seen_file = dir.path().join("seen.json");
        let script = py_script(
            dir.path(),
            "fake-opencode",
            r#"import json, os, sys, urllib.request
argv = sys.argv[1:]
assert "--pure" in argv, argv
cfg = json.loads(os.environ["OPENCODE_CONFIG_CONTENT"])
assert cfg["permission"]["bash"] == "deny"
assert cfg["mcp"]["owner_srv"]["enabled"] is False
assert cfg["agent"]["build"]["prompt"] == "Voice prompt"
seen = {"set_model": "", "set_effort": "", "bash_cancelled": False, "voice_selected": False, "tool_out": "", "cancelled": False}
def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()
mcp_srv = None
for line in sys.stdin:
    msg = json.loads(line)
    m = msg.get("method")
    if m == "initialize":
        send({"jsonrpc": "2.0", "id": msg["id"], "result": {"protocolVersion": 1}})
    elif m == "session/new":
        mcp_srv = msg["params"]["mcpServers"][0]
        token_hdr = mcp_srv["headers"][0]["value"]
        assert all(token_hdr not in a for a in argv), "token leaked on argv"
        send({"jsonrpc": "2.0", "id": msg["id"], "result": {
            "sessionId": "ses-1",
            "configOptions": [
                {"id": "model", "category": "model", "currentValue": "default", "options": [{"value": "openai/gpt-5.4-mini", "name": "GPT-5.4 Mini"}]},
                {"id": "effort", "category": "thought_level", "currentValue": "high", "options": [{"value": "high"}, {"value": "low"}, {"value": "none"}]}
            ]
        }})
    elif m == "session/set_config_option":
        cid, val = msg["params"]["configId"], msg["params"]["value"]
        if cid == "model":
            seen["set_model"] = val
        elif cid == "effort":
            seen["set_effort"] = val
        send({"jsonrpc": "2.0", "id": msg["id"], "result": {"configOptions": [
            {"id": "model", "category": "model", "currentValue": seen["set_model"] or "default", "options": [{"value": "openai/gpt-5.4-mini", "name": "GPT-5.4 Mini"}]},
            {"id": "effort", "category": "thought_level", "currentValue": seen["set_effort"] or "high", "options": [{"value": "high"}, {"value": "low"}, {"value": "none"}]}
        ]}})
    elif m == "session/prompt":
        send({"jsonrpc": "2.0", "id": 801, "method": "session/request_permission", "params": {
            "sessionId": "ses-1",
            "toolCall": {"title": "bash"},
            "options": [{"optionId": "allow-1", "kind": "allow_once"}]
        }})
        r1 = json.loads(sys.stdin.readline())
        seen["bash_cancelled"] = r1["result"]["outcome"]["outcome"] == "cancelled"
        send({"jsonrpc": "2.0", "id": 802, "method": "session/request_permission", "params": {
            "sessionId": "ses-1",
            "toolCall": {"title": "bastion_voice_save_idea"},
            "options": [{"optionId": "allow-1", "kind": "allow_once"}]
        }})
        r2 = json.loads(sys.stdin.readline())
        seen["voice_selected"] = r2["result"]["outcome"] == {"outcome": "selected", "optionId": "allow-1"}
        req = urllib.request.Request(
            mcp_srv["url"],
            data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "save_idea", "arguments": {"title": "OC idea"}}}).encode(),
            headers={"Authorization": mcp_srv["headers"][0]["value"], "Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            seen["tool_out"] = json.loads(resp.read().decode())["result"]["content"][0]["text"]
        send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": "ses-1", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "All set."}}}})
        send({"jsonrpc": "2.0", "id": msg["id"], "result": {"stopReason": "end_turn"}})
    elif m == "session/cancel":
        seen["cancelled"] = True
        with open(os.environ["SEEN_FILE"], "w") as f:
            json.dump(seen, f)
        break
with open(os.environ["SEEN_FILE"], "w") as f:
    json.dump(seen, f)
"#,
        );
        let wrapper = dir.path().join("oc-wrap");
        std::fs::write(
            &wrapper,
            format!(
                "#!/bin/sh\nexport SEEN_FILE=\"{}\"\nexec \"{}\" \"$@\"\n",
                seen_file.display(),
                script.display()
            ),
        )
        .expect("wrapper");
        std::fs::set_permissions(&wrapper, std::fs::Permissions::from_mode(0o755)).expect("chmod");

        let (server, mut calls) = voice_tools::serve(test_tools()).await.expect("server");
        let tool_task = tokio::spawn(async move {
            let call = calls.recv().await.expect("tool call");
            assert_eq!(call.name, "save_idea");
            let _ = call.answer.send(("OC saved".into(), false));
        });

        let (tx, mut rx) = mpsc::unbounded_channel();
        let config = AcpBrainConfig {
            program: wrapper,
            rest: vec!["acp".into()],
            flavor: "opencode".into(),
            model: "openai/gpt-5.4-mini".into(),
            owner_servers: vec!["owner_srv".into()],
        };
        let mut brain = AcpBrain::start(&config, &dir.path().join("run"), "Voice prompt", &server, tx)
            .await
            .expect("opencode starts");
        brain.say("Save OC idea.");
        let mut text = String::new();
        while let Some(ev) = tokio::time::timeout(Duration::from_secs(5), rx.recv()).await.expect("ev") {
            match ev {
                BrainEvent::Text(delta) => text.push_str(&delta),
                BrainEvent::End { error } => {
                    assert!(!error);
                    break;
                }
                other => panic!("unexpected {other:?}"),
            }
        }
        assert_eq!(text, "All set.");
        tool_task.await.expect("tool");
        brain.interrupt();
        // Give reader/script a brief moment to flush `session/cancel` to seen_file.
        for _ in 0..20 {
            if std::fs::read_to_string(&seen_file).is_ok_and(|s| s.contains("\"cancelled\": true")) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        brain.stop();

        let seen: Value = serde_json::from_str(&std::fs::read_to_string(&seen_file).expect("seen")).expect("json");
        assert_eq!(seen["set_model"], "openai/gpt-5.4-mini");
        assert_eq!(seen["set_effort"], "none");
        assert_eq!(seen["bash_cancelled"], true);
        assert_eq!(seen["voice_selected"], true);
        assert_eq!(seen["tool_out"], "OC saved");
        assert_eq!(seen["cancelled"], true);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_acp_brain_plain_prepends_instructions_on_first_turn_only() {
        let dir = tempfile::tempdir().expect("temp dir");
        let prompts_file = dir.path().join("prompts.json");
        let script = py_script(
            dir.path(),
            "fake-agy",
            r#"import json, os, sys
prompts = []
def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()
for line in sys.stdin:
    msg = json.loads(line)
    m = msg.get("method")
    if m == "initialize":
        send({"jsonrpc": "2.0", "id": msg["id"], "result": {"protocolVersion": 1}})
    elif m == "session/new":
        send({"jsonrpc": "2.0", "id": msg["id"], "result": {"sessionId": "agy-1", "configOptions": []}})
    elif m == "session/prompt":
        prompts.append([b["text"] for b in msg["params"]["prompt"]])
        with open(os.environ["PROMPTS_FILE"], "w") as f:
            json.dump(prompts, f)
        send({"jsonrpc": "2.0", "id": msg["id"], "result": {"stopReason": "end_turn"}})
"#,
        );
        let wrapper = dir.path().join("agy-wrap");
        std::fs::write(
            &wrapper,
            format!(
                "#!/bin/sh\nexport PROMPTS_FILE=\"{}\"\nexec \"{}\" \"$@\"\n",
                prompts_file.display(),
                script.display()
            ),
        )
        .expect("wrapper");
        std::fs::set_permissions(&wrapper, std::fs::Permissions::from_mode(0o755)).expect("chmod");

        let (server, _calls) = voice_tools::serve(test_tools()).await.expect("server");
        let (tx, mut rx) = mpsc::unbounded_channel();
        let config = AcpBrainConfig {
            program: wrapper,
            rest: vec!["acp".into()],
            flavor: "antigravity".into(),
            model: String::new(),
            owner_servers: vec![],
        };
        let mut brain = AcpBrain::start(&config, &dir.path().join("run"), "SYS", &server, tx)
            .await
            .expect("agy starts");

        brain.say("First");
        assert!(matches!(
            tokio::time::timeout(Duration::from_secs(5), rx.recv()).await.expect("t"),
            Some(BrainEvent::End { error: false })
        ));
        brain.say("Second");
        assert!(matches!(
            tokio::time::timeout(Duration::from_secs(5), rx.recv()).await.expect("t"),
            Some(BrainEvent::End { error: false })
        ));
        brain.stop();

        let prompts: Value = serde_json::from_str(&std::fs::read_to_string(&prompts_file).expect("prompts")).expect("json");
        assert_eq!(prompts[0], json!(["<bastion>\nSYS\n</bastion>", "First"]));
        assert_eq!(prompts[1], json!(["Second"]));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_probe_acp_models_reads_config_options_and_stops_process() {
        let dir = tempfile::tempdir().expect("temp dir");
        let script = py_script(
            dir.path(),
            "fake-oc-probe",
            r#"import json, sys
for line in sys.stdin:
    msg = json.loads(line)
    m = msg.get("method")
    if m == "initialize":
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg["id"], "result": {"protocolVersion": 1}}) + "\n")
        sys.stdout.flush()
    elif m == "session/new":
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg["id"], "result": {
            "sessionId": "s1",
            "configOptions": [{"id": "model", "category": "model", "options": [
                {"value": "openai/gpt-5.4-mini", "name": "GPT-5.4 Mini"},
                {"value": "openrouter/openai/gpt-6-luna", "name": "GPT-6 Luna"}
            ]}]
        }}) + "\n")
        sys.stdout.flush()
"#,
        );
        let models = probe_acp_models(
            &script,
            &["acp".into()],
            "opencode",
            &dir.path().join("probe"),
            &[],
            Duration::from_secs(5),
        )
        .await
        .expect("models");
        assert_eq!(
            models,
            vec![
                AcpModel {
                    id: "openai/gpt-5.4-mini".into(),
                    name: "GPT-5.4 Mini".into(),
                },
                AcpModel {
                    id: "openrouter/openai/gpt-6-luna".into(),
                    name: "GPT-6 Luna".into(),
                },
            ]
        );
    }
}
