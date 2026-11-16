//! Card E59 (the lead). A process of `codex app-server` (CONTRACTS-5.md
//! 5.1 and 5.9): its environment, its start with the process driver of
//! part 3, the side process that answers a few requests and ends, and what
//! the conversation reads of a request of the agent.
//!
//! The arguments come from `codex::wire` (`chat_args`, `side_args`) and the
//! sandbox profile from the engine: this file only starts what it is given.
//! **The engine builds the environment of each process with one rule**,
//! `agent_check::agent_env` of `pitwall-work` (card E61): the engine's own
//! `CODEX_` variables never reach the agent, and `CODEX_HOME` is set by the
//! account or not at all. It starts the process with exactly that list
//! (`AgentProcess::start_command`, `Side::start_command`). `environment`
//! is the same rule for a caller that gives a `Launch`; the engine does not
//! call it.

use std::path::PathBuf;
use std::time::Duration;

use pitwall_core::EngineError;
use serde_json::Value;
use tokio::sync::mpsc;
use tokio::time::Instant;

use crate::claude::driver::{AgentProcess, Output};
use crate::codex::wire::{self, ApprovalKind};
use crate::rpc::{self, Shape};

/// The start of the name of every variable that the engine never passes to
/// Codex (5.1): an engine that a developer started inside Codex must not
/// pass its settings on. `CODEX_HOME` is set again by the account.
pub const ENGINE_PREFIX: &str = "CODEX_";

/// What one process of Codex is started with: a chat process (5.1) or a
/// side process (5.9).
#[derive(Debug, Clone, Default)]
pub struct Launch {
    /// The program of the agent (3.4).
    pub program: PathBuf,
    /// Every argument after the program: the rest of `command`,
    /// `app-server` and the `-c` flags (`wire::chat_args`, `wire::side_args`).
    pub args: Vec<String>,
    /// The folder of the workspace, or `<root>/state/probe/` for a side
    /// process.
    pub cwd: PathBuf,
    /// On top of the environment of the engine, in this order: the
    /// variables of the workspace (CONTRACTS-3.md 6.2), then the `env` of
    /// the entry (3.1). A name that starts with `CODEX_` is left out.
    pub env: Vec<(String, String)>,
    /// `CODEX_HOME` of the account (13.1). `None`: the variable is not set
    /// at all, and the agent takes its default folder.
    pub codex_home: Option<PathBuf>,
}

/// The variables of this process, the engine, whose name and value are
/// both UTF-8, in their order. Another one is left out.
fn engine_env() -> Vec<(String, String)> {
    std::env::vars_os()
        .filter_map(|(name, value)| Some((name.into_string().ok()?, value.into_string().ok()?)))
        .collect()
}

/// The whole environment of a process of Codex (5.1), as the list that the
/// child gets and nothing more: the variables of `engine` (the engine's own,
/// in their order) without every name that starts with `CODEX_` and without
/// a name that `launch.env` sets; then `launch.env` in its order, without a
/// `CODEX_` name; then `CODEX_HOME` = `launch.codex_home` when it is set.
/// So the only `CODEX_` variable that the agent can get is the
/// `CODEX_HOME` of its account.
pub fn environment(launch: &Launch, engine: &[(String, String)]) -> Vec<(String, String)> {
    let set = |name: &str| launch.env.iter().any(|(own, _)| own == name);
    let mut env: Vec<(String, String)> = engine
        .iter()
        .filter(|(name, _)| !name.starts_with(ENGINE_PREFIX) && !set(name))
        .cloned()
        .collect();
    env.extend(launch.env.iter().filter(|(name, _)| !name.starts_with(ENGINE_PREFIX)).cloned());
    if let Some(home) = &launch.codex_home {
        env.push(("CODEX_HOME".to_string(), home.to_string_lossy().into_owned()));
    }
    env
}

/// The program and its arguments, as the list of `start_command`. No shell:
/// each argument is given as it is.
pub fn argv(launch: &Launch) -> Vec<String> {
    let mut argv = vec![launch.program.to_string_lossy().into_owned()];
    argv.extend(launch.args.iter().cloned());
    argv
}

/// Starts a process of Codex with the process driver
/// (`AgentProcess::start_command`, CONTRACTS-3.md 6.2: one process group,
/// stderr in the log with `label`, the line limit, and the stop by the end
/// of stdin, then `SIGTERM`, then `SIGKILL`), with exactly the variables of
/// `environment`.
pub fn start(launch: &Launch, label: &str) -> Result<(AgentProcess, mpsc::Receiver<Output>), EngineError> {
    AgentProcess::start_command(&argv(launch), &launch.cwd, &environment(launch, &engine_env()), label)
}

/// The kind of an approval request of the agent (9.2), from its method and
/// its params: `item/commandExecution/requestApproval`,
/// `item/fileChange/requestApproval`, and `mcpServer/elicitation/request`
/// with the `mode` `form` and `_meta.codex_approval_kind` `mcp_tool_call`
/// (5.8). `None` for every other request: one of "the others" of 5.8.
pub fn approval_kind(request: &Value) -> Option<ApprovalKind> {
    let params = request.get("params").unwrap_or(&Value::Null);
    match request.get("method").and_then(Value::as_str)? {
        "item/commandExecution/requestApproval" => Some(ApprovalKind::Command),
        "item/fileChange/requestApproval" => Some(ApprovalKind::FileChange),
        "mcpServer/elicitation/request"
            if params.get("mode").and_then(Value::as_str) == Some("form")
                && params
                    .get("_meta")
                    .and_then(|meta| meta.get("codex_approval_kind"))
                    .and_then(Value::as_str)
                    == Some("mcp_tool_call") =>
        {
            Some(ApprovalKind::McpTool)
        }
        _ => None,
    }
}

/// Why a side process gave no answer (5.9). For the log: `Start` can name
/// the program by its path, and `Answer` holds the message of the agent.
#[derive(Debug, thiserror::Error)]
pub enum SideError {
    #[error("the side process did not start: {0}")]
    Start(String),
    #[error("the side process did not answer in time")]
    Wait,
    #[error("the side process ended before it answered")]
    Ended,
    #[error("the side process answered with an error: {0}")]
    Answer(String),
    #[error("a line for the side process could not be written")]
    Write,
}

/// One side process of Codex (5.9): `<program> … app-server` with the
/// flags of `wire::side_args`, no thread, nothing of it in a journal. It
/// lives until `end`, and at most the `wait` of `start` in all.
pub struct Side {
    process: AgentProcess,
    output: mpsc::Receiver<Output>,
    /// The ID of the next request: 1 is `initialize`.
    next_id: u64,
    deadline: Instant,
}

impl Side {
    /// Starts the side process and does `initialize` (`version` is the
    /// build of the engine) and `initialized` (5.2 steps 1 and 2). From now
    /// on every answer must come before `wait` is over, in all.
    pub async fn start(launch: &Launch, version: &str, wait: Duration) -> Result<Side, SideError> {
        Side::start_command(&argv(launch), &launch.cwd, &environment(launch, &engine_env()), version, wait).await
    }

    /// `start` with the program and its arguments (`argv`), the folder and
    /// exactly the variables `env` that the caller built: the engine builds
    /// them with the one rule of the variables of an agent (card E61).
    pub async fn start_command(
        argv: &[String],
        cwd: &std::path::Path,
        env: &[(String, String)],
        version: &str,
        wait: Duration,
    ) -> Result<Side, SideError> {
        let deadline = Instant::now() + wait;
        let (process, output) = AgentProcess::start_command(argv, cwd, env, "side").map_err(|error| SideError::Start(error.message))?;
        let mut side = Side {
            process,
            output,
            next_id: 1,
            deadline,
        };
        let answered = side.ask(|id| wire::initialize(id, version)).await;
        if let Err(error) = answered {
            side.end();
            return Err(error);
        }
        if side.process.write_line(&wire::initialized()).await.is_err() {
            side.end();
            return Err(SideError::Write);
        }
        Ok(side)
    }

    /// One request: the line that `line` makes with the next ID, then the
    /// lines of the agent up to the answer with that ID. Its `result`, or
    /// `Answer` with the message of an error answer. Every other line is
    /// read and dropped. At the deadline: `Wait`.
    pub async fn ask(&mut self, line: impl FnOnce(u64) -> Vec<u8>) -> Result<Value, SideError> {
        let id = self.next_id;
        self.next_id += 1;
        self.process.write_line(&line(id)).await.map_err(|_| SideError::Write)?;
        let wanted = Value::from(id);
        loop {
            let next = tokio::time::timeout_at(self.deadline, self.output.recv()).await;
            let line = match next {
                Err(_) => return Err(SideError::Wait),
                Ok(None) | Ok(Some(Output::Exit { .. })) => return Err(SideError::Ended),
                Ok(Some(Output::NotWritten)) => return Err(SideError::Write),
                Ok(Some(Output::TooLong)) => continue,
                Ok(Some(Output::Line(line))) => line,
            };
            let Ok(message) = serde_json::from_slice::<Value>(&line) else {
                continue;
            };
            match rpc::shape(&message) {
                Shape::Result { id } if *id == wanted => return Ok(message.get("result").cloned().unwrap_or(Value::Null)),
                Shape::Error { id, message, .. } if *id == wanted => return Err(SideError::Answer(message.to_string())),
                _ => {}
            }
        }
    }

    /// Closes stdin: Codex ends with status 0. The stop sequence of the
    /// driver runs beside the caller, which never waits for it.
    pub fn end(mut self) {
        tokio::spawn(async move {
            self.process.stop().await;
            // The output is read to its end, so the driver's tasks end too.
            while self.output.recv().await.is_some() {}
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::os::unix::fs::PermissionsExt;

    fn launch(dir: &std::path::Path, script: &str) -> Launch {
        let program = dir.join("agent");
        std::fs::write(&program, format!("#!/bin/sh\n{script}\n")).expect("script");
        std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).expect("mode");
        Launch {
            program,
            args: vec!["app-server".to_string()],
            cwd: dir.to_path_buf(),
            env: Vec::new(),
            codex_home: None,
        }
    }

    fn pairs(list: &[(&str, &str)]) -> Vec<(String, String)> {
        list.iter().map(|(name, value)| (name.to_string(), value.to_string())).collect()
    }

    #[test]
    fn e59_no_codex_variable_of_the_engine_reaches_the_agent() {
        let launch = Launch {
            program: PathBuf::from("/bin/codex"),
            args: vec!["app-server".to_string()],
            cwd: PathBuf::from("/w"),
            env: pairs(&[("PITWALL_PORT", "4010"), ("CODEX_PLANTED", "1"), ("LANG", "C")]),
            codex_home: None,
        };
        let engine = pairs(&[
            ("CODEX_HOME", "/home/ana/.codex-x"),
            ("CODEX_SANDBOX", "seatbelt"),
            ("PATH", "/usr/bin"),
            ("LANG", "fr"),
            ("OPENCODE_CONFIG_DIR", "/o"),
        ]);
        assert_eq!(
            environment(&launch, &engine),
            pairs(&[
                ("PATH", "/usr/bin"),
                ("OPENCODE_CONFIG_DIR", "/o"),
                ("PITWALL_PORT", "4010"),
                ("LANG", "C"),
            ]),
            "no CODEX_ variable, the workspace and the entry win"
        );
        let with_home = Launch {
            codex_home: Some(PathBuf::from("/home/ana/.codex-b")),
            ..launch.clone()
        };
        let env = environment(&with_home, &engine);
        assert_eq!(env.last(), Some(&("CODEX_HOME".to_string(), "/home/ana/.codex-b".to_string())));
        assert_eq!(env.iter().filter(|(name, _)| name.starts_with("CODEX_")).count(), 1);
        assert_eq!(argv(&launch), ["/bin/codex", "app-server"]);
    }

    #[tokio::test]
    async fn e59_the_process_gets_exactly_its_environment() {
        let dir = tempfile::tempdir().expect("temp dir");
        let mut launch = launch(dir.path(), "env > env.txt; read line");
        launch.env = pairs(&[("PITWALL_WORKSPACE", "lima")]);
        launch.codex_home = Some(dir.path().join(".codex-b"));
        let (mut process, mut output) = start(&launch, "test").expect("started");
        let file = dir.path().join("env.txt");
        let deadline = std::time::Instant::now() + Duration::from_secs(20);
        while !std::fs::read_to_string(&file).is_ok_and(|text| text.contains("CODEX_HOME")) {
            assert!(std::time::Instant::now() < deadline, "the stand-in wrote no environment");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        process.stop().await;
        while output.recv().await.is_some() {}
        let text = std::fs::read_to_string(&file).expect("env");
        assert!(text.lines().any(|line| line == "PITWALL_WORKSPACE=lima"), "{text}");
        let homes: Vec<String> = text.lines().filter(|line| line.starts_with("CODEX_")).map(str::to_string).collect();
        assert_eq!(homes, [format!("CODEX_HOME={}", dir.path().join(".codex-b").display())]);
    }

    #[test]
    fn e59_the_three_approvals_and_the_others() {
        let request = |method: &str, params: Value| json!({"id": 0, "method": method, "params": params});
        assert!(matches!(
            approval_kind(&request("item/commandExecution/requestApproval", json!({}))),
            Some(ApprovalKind::Command)
        ));
        assert!(matches!(
            approval_kind(&request("item/fileChange/requestApproval", json!({}))),
            Some(ApprovalKind::FileChange)
        ));
        let mcp = json!({"mode": "form", "_meta": {"codex_approval_kind": "mcp_tool_call"}});
        assert!(matches!(
            approval_kind(&request("mcpServer/elicitation/request", mcp)),
            Some(ApprovalKind::McpTool)
        ));
        // Another mode, no such `_meta`, another request: one of the others.
        let url = json!({"mode": "url", "_meta": {"codex_approval_kind": "mcp_tool_call"}});
        assert!(approval_kind(&request("mcpServer/elicitation/request", url)).is_none());
        assert!(approval_kind(&request("mcpServer/elicitation/request", json!({"mode": "form"}))).is_none());
        assert!(approval_kind(&request("item/tool/requestUserInput", json!({}))).is_none());
    }

    /// A side process that answers `initialize` and then its one request.
    const ANSWERS: &str = r#"read line; echo '{"id":1,"result":{}}'
read line; read line
echo '{"method":"remoteControl/status/changed","params":{}}'
echo '{"id":2,"result":{"config":{"mcp_servers":{"alpha":{}}}}}'
read line"#;

    #[tokio::test]
    async fn e59_a_side_process_answers_and_ends() {
        let dir = tempfile::tempdir().expect("temp dir");
        let mut side = Side::start(&launch(dir.path(), ANSWERS), "1", Duration::from_secs(20))
            .await
            .expect("started");
        let answer = side.ask(wire::config_read).await.expect("answered");
        assert_eq!(answer["config"]["mcp_servers"], json!({"alpha": {}}));
        side.end();
    }

    #[tokio::test]
    async fn e59_a_side_process_that_does_not_answer_fails_at_its_wait() {
        let dir = tempfile::tempdir().expect("temp dir");
        // It answers `initialize`, then reads and says nothing.
        let silent = launch(dir.path(), "read line; echo '{\"id\":1,\"result\":{}}'; exec cat > /dev/null");
        let wait = Duration::from_secs(3);
        let started = std::time::Instant::now();
        // The wait counts from the start: on a loaded host the start of a
        // shell alone can use it up, and that is the same wait at its limit.
        match Side::start(&silent, "1", wait).await {
            Ok(mut side) => {
                assert!(matches!(side.ask(wire::config_read).await, Err(SideError::Wait)));
                side.end();
            }
            Err(error) => assert!(matches!(error, SideError::Wait), "{error}"),
        }
        let took = started.elapsed();
        assert!(took >= wait && took < wait + Duration::from_secs(10), "{took:?}");
        // One that never answers `initialize` fails its start at the wait.
        let mute = launch(dir.path(), "exec cat > /dev/null");
        assert!(matches!(
            Side::start(&mute, "1", Duration::from_millis(300)).await,
            Err(SideError::Wait)
        ));
    }

    #[tokio::test]
    async fn e59_a_side_process_error_and_end() {
        let dir = tempfile::tempdir().expect("temp dir");
        let refuses = launch(
            dir.path(),
            "read line; echo '{\"id\":1,\"error\":{\"code\":-32600,\"message\":\"Not logged in\"}}'",
        );
        match Side::start(&refuses, "1", Duration::from_secs(20)).await {
            Err(SideError::Answer(message)) => assert_eq!(message, "Not logged in"),
            other => panic!("not an error answer: {:?}", other.err()),
        }
        let dies = launch(dir.path(), "read line; exit 3");
        assert!(matches!(
            Side::start(&dies, "1", Duration::from_secs(20)).await,
            Err(SideError::Ended)
        ));
        let missing = Launch {
            program: dir.path().join("none"),
            ..launch(dir.path(), "")
        };
        assert!(matches!(
            Side::start(&missing, "1", Duration::from_secs(1)).await,
            Err(SideError::Start(_))
        ));
    }
}
