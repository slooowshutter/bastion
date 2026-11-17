//! Card E59 (the lead). A process of `codex app-server` (CONTRACTS-5.md
//! 5.1 and 5.9): the side process that answers a few requests and ends, and
//! what the conversation reads of a request of the agent.
//!
//! The arguments come from `codex::wire` (`chat_args`, `side_args`) and the
//! sandbox profile from the engine: this file only starts what it is given.
//! **The engine builds the environment of each process with one rule**,
//! `agent_check::chat_env` of `pitwall-work` (card E61): the engine's own
//! `CODEX_` variables never reach the agent, and `CODEX_HOME` is set by the
//! account or not at all. It starts the process with exactly that list
//! (`AgentProcess::start_command`, `Side::start_command`). The tests of
//! that rule are those of `chat_env` (E61 round 2, item 6).

use std::time::Duration;

use serde_json::Value;
use tokio::sync::mpsc;
use tokio::time::Instant;

use crate::claude::driver::{AgentProcess, Output};
use crate::codex::wire::{self, ApprovalKind};
use crate::rpc::{self, Shape};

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
    /// Starts the side process with the program and its arguments
    /// (`argv`), the folder and exactly the variables `env` that the caller
    /// built (the engine builds them with `agent_check::chat_env`, card
    /// E61), and does `initialize` (`version` is the build of the engine)
    /// and `initialized` (5.2 steps 1 and 2). From now on every answer must
    /// come before `wait` is over, in all.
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

    /// A script in the place of Codex, as the program and arguments of
    /// `Side::start_command`.
    fn agent(dir: &std::path::Path, script: &str) -> Vec<String> {
        let program = dir.join("agent");
        std::fs::write(&program, format!("#!/bin/sh\n{script}\n")).expect("script");
        std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).expect("mode");
        vec![program.to_string_lossy().into_owned(), "app-server".to_string()]
    }

    /// The side process of the engine: in its folder, with the variables
    /// that the engine gives it (`chat_env`; here none but `PATH`).
    async fn side(dir: &std::path::Path, script: &str, wait: Duration) -> Result<Side, SideError> {
        let env = [("PATH".to_string(), "/usr/bin:/bin".to_string())];
        Side::start_command(&agent(dir, script), dir, &env, "1", wait).await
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
        let mut side = side(dir.path(), ANSWERS, Duration::from_secs(20)).await.expect("started");
        let answer = side.ask(wire::config_read).await.expect("answered");
        assert_eq!(answer["config"]["mcp_servers"], json!({"alpha": {}}));
        side.end();
    }

    #[tokio::test]
    async fn e59_a_side_process_that_does_not_answer_fails_at_its_wait() {
        let dir = tempfile::tempdir().expect("temp dir");
        // It answers `initialize`, then reads and says nothing.
        let silent = "read line; echo '{\"id\":1,\"result\":{}}'; exec cat > /dev/null";
        let wait = Duration::from_secs(3);
        let started = std::time::Instant::now();
        // The wait counts from the start: on a loaded host the start of a
        // shell alone can use it up, and that is the same wait at its limit.
        match side(dir.path(), silent, wait).await {
            Ok(mut side) => {
                assert!(matches!(side.ask(wire::config_read).await, Err(SideError::Wait)));
                side.end();
            }
            Err(error) => assert!(matches!(error, SideError::Wait), "{error}"),
        }
        let took = started.elapsed();
        assert!(took >= wait && took < wait + Duration::from_secs(10), "{took:?}");
        // One that never answers `initialize` fails its start at the wait.
        assert!(matches!(
            side(dir.path(), "exec cat > /dev/null", Duration::from_millis(300)).await,
            Err(SideError::Wait)
        ));
    }

    #[tokio::test]
    async fn e59_a_side_process_error_and_end() {
        let dir = tempfile::tempdir().expect("temp dir");
        let refuses = "read line; echo '{\"id\":1,\"error\":{\"code\":-32600,\"message\":\"Not logged in\"}}'";
        match side(dir.path(), refuses, Duration::from_secs(20)).await {
            Err(SideError::Answer(message)) => assert_eq!(message, "Not logged in"),
            other => panic!("not an error answer: {:?}", other.err()),
        }
        assert!(matches!(
            side(dir.path(), "read line; exit 3", Duration::from_secs(20)).await,
            Err(SideError::Ended)
        ));
        let missing = [dir.path().join("none").to_string_lossy().into_owned()];
        assert!(matches!(
            Side::start_command(&missing, dir.path(), &[], "1", Duration::from_secs(1)).await,
            Err(SideError::Start(_))
        ));
    }
}
