//! Card E36 (lead). One `claude` process in stream mode: its command line,
//! its pipes and its stop (CONTRACTS-3.md section 6.2). The driver knows no
//! frame: it moves lines. The session manager decides what they mean.

use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use bastion_core::EngineError;
use bastion_core::limits::{AGENT_KILL_WAIT, AGENT_STDERR_LINE_MAX, AGENT_STOP_WAIT, JOURNAL_RECORD_MAX_BYTES, TOOL_DRAIN};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::process::{ChildStdin, Command};
use tokio::sync::{mpsc, watch};

/// What one agent process is started with.
#[derive(Debug, Clone, Default)]
pub struct Spec {
    /// The `claude` program, or a stand-in with its own first arguments.
    pub program: Vec<String>,
    /// The folder of the workspace.
    pub cwd: PathBuf,
    /// Variables on top of the environment of the engine. Of the engine's
    /// own, `CLAUDECODE` and every `CLAUDE_CODE_*` that this list does not
    /// set are removed.
    pub env: Vec<(String, String)>,
    /// `CLAUDE_CONFIG_DIR`. `None`: the default folder of the agent, and
    /// the variable is not set at all (CONTRACTS-3.md 3.2).
    pub config_dir: Option<PathBuf>,
    /// Empty: the default of the agent.
    pub model: String,
    pub effort: String,
    /// The start instruction.
    pub system_append: String,
    /// The JSON of `--mcp-config`: the entry of the tool hub (CONTRACTS-3.md
    /// 16.3). Empty: no hub flags.
    pub mcp_config: String,
    /// The value of `--allowedTools`: the hub tools that only read.
    pub allowed_tools: String,
    /// The flags of a thread of Chief, right after the hub's: those with
    /// which it reads nothing of its folder (CONTRACTS-30.md 4.3,
    /// `--setting-sources user --strict-mcp-config`). The engine gives
    /// them; empty for every other chat.
    pub thread_flags: Vec<String>,
    /// The session of the agent to go on with. Empty: a new one.
    pub resume: String,
    /// The built-in tools that are off, for `--disallowedTools` (CONTRACTS-4.md
    /// 10.5). Empty: no flag. `arguments` reads it from card E413.
    pub disallowed_tools: Vec<String>,
    /// The JSON of `--agents`: the sub-agents of the chat's organization
    /// (CONTRACTS-4.md 12.3). Empty: no flag. `arguments` reads it from card E413.
    pub agents_json: String,
    /// The debug file of this process, which the engine made empty before
    /// the spawn (CONTRACTS-12.md section 3). `None`: no debug flags.
    pub debug_file: Option<PathBuf>,
    /// The approval mode of the agent (CONTRACTS-12.md 9.6): `AUTO` gives
    /// `--permission-mode auto`. `ASK`, and `UNSPECIFIED` (the default
    /// here), give `--permission-mode default`: Claude asks, whatever the
    /// owner's own `permissions.defaultMode` says.
    pub approval_mode: pb::ApprovalMode,
}

/// The flags of the stream form of `claude`, JSON lines on stdin and
/// stdout: the start of the arguments of a chat (CONTRACTS-3.md 6.2) and of
/// the limit probe (17.1).
pub(crate) const STREAM_FLAGS: [&str; 5] = ["--input-format", "stream-json", "--output-format", "stream-json", "--verbose"];

/// The categories of Claude's debug file: the hook and server lines of
/// CONTRACTS-12.md 2.4 and the `[STARTUP]` lines, and a small file.
const DEBUG_CATEGORIES: &str = "--debug=hooks,mcp,startup";

/// The arguments after the program, in the order of CONTRACTS-3.md 6.2.
pub fn arguments(spec: &Spec) -> Vec<String> {
    let mut args: Vec<String> = STREAM_FLAGS
        .iter()
        .chain(&["--include-partial-messages", "--permission-prompt-tool", "stdio"])
        .map(|arg| arg.to_string())
        .collect();
    // CONTRACTS-12.md 9.6: right after `--permission-prompt-tool stdio`,
    // which stays for questions that need an answer.
    let mode = match spec.approval_mode {
        pb::ApprovalMode::Auto => "auto",
        pb::ApprovalMode::ApproveAll => "bypassPermissions",
        pb::ApprovalMode::Ask | pb::ApprovalMode::Unspecified => "default",
    };
    args.extend(["--permission-mode".to_string(), mode.to_string()]);
    for (flag, value) in [("--model", &spec.model), ("--effort", &spec.effort)] {
        if !value.is_empty() {
            args.extend([flag.to_string(), value.clone()]);
        }
    }
    args.extend(["--append-system-prompt".to_string(), spec.system_append.clone()]);
    if !spec.mcp_config.is_empty() {
        args.extend(["--mcp-config".to_string(), spec.mcp_config.clone()]);
        args.extend(["--allowedTools".to_string(), spec.allowed_tools.clone()]);
    }
    args.extend(spec.thread_flags.iter().cloned());
    // Claude splits this list at a comma: each name is checked to hold none
    // (CONTRACTS-4.md 10.1).
    if !spec.disallowed_tools.is_empty() {
        args.extend(["--disallowedTools".to_string(), spec.disallowed_tools.join(",")]);
    }
    if !spec.agents_json.is_empty() {
        args.extend(["--agents".to_string(), spec.agents_json.clone()]);
    }
    // CONTRACTS-12.md section 3: after the flags of CONTRACTS-3.md 6.2,
    // before `--resume`.
    if let Some(file) = &spec.debug_file {
        args.extend([
            DEBUG_CATEGORIES.to_string(),
            "--debug-file".to_string(),
            file.to_string_lossy().into_owned(),
        ]);
    }
    if !spec.resume.is_empty() {
        args.extend(["--resume".to_string(), spec.resume.clone()]);
    }
    args
}

/// What the process gives, in order. `Exit` is the last one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Output {
    /// One line of stdout, with no line end.
    Line(Vec<u8>),
    /// A line longer than `JOURNAL_RECORD_MAX_BYTES` was dropped.
    TooLong,
    /// A line for the agent was not written within `AGENT_STOP_WAIT`: the
    /// agent does not read. No line is written after it.
    NotWritten,
    /// The process ended, and stdout was read to its end, or for
    /// `TOOL_DRAIN` after the end when something else holds it open.
    Exit { code: Option<i32>, signal: Option<String> },
}

/// One running agent process.
pub struct AgentProcess {
    pid: u32,
    /// The lines that wait for the writer task. `None`: stdin is closed.
    stdin: Option<mpsc::UnboundedSender<Vec<u8>>>,
    exited: watch::Receiver<bool>,
}

impl AgentProcess {
    /// Starts the process. Its output comes on the receiver. `chat_id` is
    /// only for the log lines of its stderr.
    pub fn start(spec: &Spec, chat_id: &str) -> Result<(AgentProcess, mpsc::Receiver<Output>), EngineError> {
        let Some((program, first)) = spec.program.split_first() else {
            return Err(EngineError::new(ErrorCode::NotFound, "no program for the agent"));
        };
        let mut command = Command::new(program);
        command
            .args(first)
            .args(arguments(spec))
            .current_dir(&spec.cwd)
            .envs(spec.env.iter().map(|(key, value)| (key.as_str(), value.as_str())));
        clean_env(&mut command, spec.config_dir.as_deref(), &spec.env);
        spawn(command, program, chat_id)
    }

    /// Starts an agent process of another kind (CONTRACTS-5.md 5.1, 7.1):
    /// `argv[0]` with the arguments `argv[1..]`, in `cwd`, with exactly the
    /// variables of `env` (the environment of the engine is cleared first:
    /// the caller builds the whole list). The pipes, the process group, the
    /// stderr lines in the log with `chat_id`, the line limit and the stop
    /// sequence are those of `start` (CONTRACTS-3.md 6.2). No shell.
    pub fn start_command(
        argv: &[String],
        cwd: &Path,
        env: &[(String, String)],
        chat_id: &str,
    ) -> Result<(AgentProcess, mpsc::Receiver<Output>), EngineError> {
        let Some((program, args)) = argv.split_first() else {
            return Err(EngineError::new(ErrorCode::NotFound, "no program for the agent"));
        };
        let mut command = Command::new(program);
        command
            .args(args)
            .current_dir(cwd)
            .env_clear()
            .envs(env.iter().map(|(key, value)| (key.as_str(), value.as_str())));
        spawn(command, program, chat_id)
    }

    pub fn pid(&self) -> u32 {
        self.pid
    }

    /// One line for the stdin of the agent. `line` has no line end. The
    /// writer task of the process writes it: this call never waits for the
    /// agent. A line that is not written within `AGENT_STOP_WAIT` comes
    /// back as `Output::NotWritten`.
    pub async fn write_line(&mut self, line: &[u8]) -> Result<(), EngineError> {
        let stopping = || EngineError::new(ErrorCode::FailedPrecondition, "the agent process is stopping");
        let mut bytes = Vec::with_capacity(line.len() + 1);
        bytes.extend_from_slice(line);
        bytes.push(b'\n');
        self.stdin.as_ref().ok_or_else(stopping)?.send(bytes).map_err(|_| stopping())
    }

    /// Stops the process: stdin is closed after the lines that wait, then `SIGTERM` to its group after
    /// `AGENT_STOP_WAIT`, then `SIGKILL` after `AGENT_KILL_WAIT`. When the
    /// process ended by itself, what is left of its group gets the same two
    /// signals. Returns when the process ended. Its `Exit` comes on the
    /// receiver as always.
    pub async fn stop(&mut self) {
        self.stdin = None;
        if !self.wait_exit(AGENT_STOP_WAIT).await {
            self.signal(rustix::process::Signal::TERM);
            if !self.wait_exit(AGENT_KILL_WAIT).await {
                self.signal(rustix::process::Signal::KILL);
                self.wait_exit(Duration::from_secs(60)).await;
                return;
            }
        }
        // The leader ended, by itself or by `SIGTERM`. A background command
        // of the agent can live on in its group: it ends with the agent.
        if self.signal(rustix::process::Signal::TERM) {
            kill_rest_of_group(self.pid).await;
        }
    }

    /// Ends the process and its group at once (CONTRACTS-5.md 5.10, the
    /// stop that the check of the project's own config causes): `SIGKILL`
    /// to its group first, then stdin is closed. The agent sees no end of
    /// its stdin and no `SIGTERM`, so it runs nothing of its own at its end
    /// (a Claude that ends by itself runs its `SessionEnd` hooks). Its
    /// `Exit` comes on the receiver as always.
    pub fn kill(&mut self) {
        self.signal(rustix::process::Signal::KILL);
        self.stdin = None;
    }

    async fn wait_exit(&mut self, limit: Duration) -> bool {
        let ended = async {
            while !*self.exited.borrow_and_update() {
                if self.exited.changed().await.is_err() {
                    break;
                }
            }
        };
        tokio::time::timeout(limit, ended).await.is_ok()
    }

    /// A signal to the group of the process. False: the group has no member.
    fn signal(&self, signal: rustix::process::Signal) -> bool {
        signal_group(self.pid, signal)
    }
}

/// The environment of a `claude` process: of the engine's own variables,
/// `CLAUDECODE` and every `CLAUDE_CODE_*` are removed (an engine that was
/// started inside another agent must not pass the settings of that agent
/// on), but for those that `keep` sets: the engine's choice, or the
/// workspace's (`CLAUDE_CODE_MAX_RETRIES`, CONTRACTS-3.md 5.11 rule 6). And
/// `CLAUDE_CONFIG_DIR` is `config_dir`, or not set at all.
pub(crate) fn clean_env(command: &mut Command, config_dir: Option<&Path>, keep: &[(String, String)]) {
    for (name, _) in std::env::vars_os() {
        let text = name.to_string_lossy();
        let kept = keep.iter().any(|(key, _)| *key == text);
        if (text == "CLAUDECODE" || text.starts_with("CLAUDE_CODE_")) && !kept {
            command.env_remove(&name);
        }
    }
    match config_dir {
        Some(dir) => command.env("CLAUDE_CONFIG_DIR", dir),
        None => command.env_remove("CLAUDE_CONFIG_DIR"),
    };
}

/// A signal to the process group `pid`. False: the group has no member.
///
/// Also after the end of the leader: the number of a group is not given
/// to another process while the group has a member.
pub(crate) fn signal_group(pid: u32, signal: rustix::process::Signal) -> bool {
    let Some(group) = rustix::process::Pid::from_raw(pid as i32) else {
        return false;
    };
    match rustix::process::kill_process_group(group, signal) {
        Ok(()) => true,
        Err(rustix::io::Errno::SRCH) => false,
        Err(error) => {
            tracing::warn!(%error, pid, "a signal to the group of an agent process failed");
            false
        }
    }
}

/// After a `SIGTERM` to the group `pid`: `SIGKILL` to what is left of it
/// once `AGENT_KILL_WAIT` has passed. Returns when the group has no member
/// or got the `SIGKILL`.
pub(crate) async fn kill_rest_of_group(pid: u32) {
    let deadline = tokio::time::Instant::now() + AGENT_KILL_WAIT;
    let lives = || rustix::process::Pid::from_raw(pid as i32).is_some_and(|group| rustix::process::test_kill_process_group(group).is_ok());
    while lives() {
        if tokio::time::Instant::now() >= deadline {
            signal_group(pid, rustix::process::Signal::KILL);
            return;
        }
        tokio::time::sleep(GROUP_LOOK).await;
    }
}

/// The part of a start that every kind shares (CONTRACTS-3.md 6.2): the
/// three pipes, the process group, the end of the process with its
/// children (`kill_on_drop`), and the writer, reader and stderr tasks.
/// `command` has its program, its arguments, its folder and its
/// environment; `program` names it in the error of a start that failed.
fn spawn(mut command: Command, program: &str, chat_id: &str) -> Result<(AgentProcess, mpsc::Receiver<Output>), EngineError> {
    command
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        // The leader of its own group: a stop reaches what it started.
        .process_group(0)
        .kill_on_drop(true);
    let mut child = command
        .spawn()
        .map_err(|error| EngineError::new(ErrorCode::SpawnFailed, format!("the agent {program} did not start: {error}")))?;
    let pid = child
        .id()
        .ok_or_else(|| EngineError::internal("the agent process", "it has no process ID"))?;
    let (stdin, queued) = mpsc::unbounded_channel();
    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    let (lines, output) = mpsc::channel(256);
    let (set_exited, exited) = watch::channel(false);
    if let Some(pipe) = child.stdin.take() {
        tokio::spawn(write_lines(pipe, queued, lines.clone()));
    }

    if let Some(stderr) = stderr {
        let chat = chat_id.to_string();
        tokio::spawn(stderr_lines(stderr, move |line| {
            tracing::info!(chat = %chat, "agent stderr: {}", String::from_utf8_lossy(line).trim_end());
        }));
    }
    tokio::spawn(async move {
        let read = async {
            if let Some(stdout) = stdout {
                read_lines(stdout, &lines).await;
            }
        };
        tokio::pin!(read);
        let ended = tokio::select! {
            _ = &mut read => None,
            status = child.wait() => Some(status),
        };
        let status = match ended {
            Some(status) => {
                let _ = set_exited.send(true);
                // A process that the agent left behind, outside its
                // group, can hold the pipe open for ever.
                let _ = tokio::time::timeout(TOOL_DRAIN, &mut read).await;
                status
            }
            None => child.wait().await,
        };
        let (code, signal) = match status {
            Ok(status) => {
                use std::os::unix::process::ExitStatusExt;
                (status.code(), status.signal().map(signal_name))
            }
            Err(error) => {
                tracing::warn!(%error, "the end of an agent process could not be read");
                (None, None)
            }
        };
        let _ = set_exited.send(true);
        let _ = lines.send(Output::Exit { code, signal }).await;
    });
    Ok((
        AgentProcess {
            pid,
            stdin: Some(stdin),
            exited,
        },
        output,
    ))
}

/// Between two looks at the group of a process that was told to end.
const GROUP_LOOK: Duration = Duration::from_millis(50);

fn signal_name(number: i32) -> String {
    match number {
        1 => "HUP".to_string(),
        2 => "INT".to_string(),
        9 => "KILL".to_string(),
        15 => "TERM".to_string(),
        other => other.to_string(),
    }
}

/// The writer task of one process: the lines of `write_line`, in order.
/// The end of the queue closes the stdin of the agent.
async fn write_lines(mut stdin: ChildStdin, mut queued: mpsc::UnboundedReceiver<Vec<u8>>, output: mpsc::Sender<Output>) {
    while let Some(line) = queued.recv().await {
        let write = async {
            stdin.write_all(&line).await?;
            stdin.flush().await
        };
        match tokio::time::timeout(AGENT_STOP_WAIT, write).await {
            Ok(Ok(())) => {}
            // The agent closed its stdin: it ends, and its end says the rest.
            Ok(Err(error)) => {
                tracing::warn!(%error, "a line for an agent process could not be written");
                return;
            }
            Err(_) => {
                let _ = output.send(Output::NotWritten).await;
                return;
            }
        }
    }
}

/// Reads stderr to its end, and gives `each` at most `AGENT_STDERR_LINE_MAX`
/// bytes of each line: at its line end, or as soon as it holds that much.
/// What follows of such a line is dropped, so the memory has a limit.
async fn stderr_lines(mut stderr: impl tokio::io::AsyncRead + Unpin, mut each: impl FnMut(&[u8])) {
    let mut buf = vec![0u8; AGENT_STDERR_LINE_MAX];
    let mut line: Vec<u8> = Vec::new();
    let mut dropping = false;
    loop {
        let n = match stderr.read(&mut buf).await {
            Ok(0) | Err(_) => break,
            Ok(n) => n,
        };
        for piece in buf[..n].split_inclusive(|byte| *byte == b'\n') {
            if !dropping {
                let room = AGENT_STDERR_LINE_MAX - line.len();
                line.extend_from_slice(&piece[..piece.len().min(room)]);
            }
            let ended = piece.ends_with(b"\n");
            if !dropping && (ended || line.len() == AGENT_STDERR_LINE_MAX) {
                each(&line);
                line.clear();
            }
            dropping = !ended && (dropping || line.is_empty());
        }
    }
    // A last line with no line end.
    if !line.is_empty() {
        each(&line);
    }
}

/// Reads stdout to its end, one `Output::Line` for each line. A line above
/// the limit is dropped, and the read goes on at the next line end.
async fn read_lines(mut stdout: impl tokio::io::AsyncRead + Unpin, lines: &mpsc::Sender<Output>) {
    let mut buf = vec![0u8; 64 * 1024];
    let mut line: Vec<u8> = Vec::new();
    let mut dropping = false;
    loop {
        let n = match stdout.read(&mut buf).await {
            Ok(0) | Err(_) => break,
            Ok(n) => n,
        };
        let mut rest = &buf[..n];
        while let Some(end) = rest.iter().position(|byte| *byte == b'\n') {
            if dropping {
                dropping = false;
            } else {
                line.extend_from_slice(&rest[..end]);
                let whole = std::mem::take(&mut line);
                let output = if whole.len() > JOURNAL_RECORD_MAX_BYTES {
                    Output::TooLong
                } else {
                    Output::Line(whole)
                };
                if !matches!(&output, Output::Line(bytes) if bytes.is_empty()) && lines.send(output).await.is_err() {
                    return;
                }
            }
            rest = &rest[end + 1..];
        }
        if dropping {
            continue;
        }
        line.extend_from_slice(rest);
        if line.len() > JOURNAL_RECORD_MAX_BYTES {
            line = Vec::new();
            dropping = true;
            if lines.send(Output::TooLong).await.is_err() {
                return;
            }
        }
    }
    // A last line with no line end.
    if !dropping && !line.is_empty() {
        let _ = lines.send(Output::Line(line)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec(script: &str) -> Spec {
        Spec {
            program: vec!["/bin/sh".to_string(), "-c".to_string(), script.to_string(), "sh".to_string()],
            cwd: std::env::temp_dir(),
            system_append: "start".to_string(),
            ..Spec::default()
        }
    }

    async fn all(mut output: mpsc::Receiver<Output>) -> Vec<Output> {
        let mut got = Vec::new();
        while let Some(one) = output.recv().await {
            let last = matches!(one, Output::Exit { .. });
            got.push(one);
            if last {
                break;
            }
        }
        got
    }

    #[test]
    fn e36_the_arguments_are_those_of_the_contract() {
        let mut spec = spec("");
        assert_eq!(
            arguments(&spec).join(" "),
            "--input-format stream-json --output-format stream-json --verbose --include-partial-messages \
             --permission-prompt-tool stdio --permission-mode default --append-system-prompt start"
        );
        spec.model = "sonnet".to_string();
        spec.effort = "high".to_string();
        spec.resume = "abc".to_string();
        let args = arguments(&spec);
        assert_eq!(
            args[10..].join(" "),
            "--model sonnet --effort high --append-system-prompt start --resume abc"
        );
        // The hub (third version of the contract, 16.3): after the start instruction.
        spec.mcp_config = "{}".to_string();
        spec.allowed_tools = "mcp__bastion__workspace_info".to_string();
        assert_eq!(
            arguments(&spec)[10..].join(" "),
            "--model sonnet --effort high --append-system-prompt start --mcp-config {} \
             --allowedTools mcp__bastion__workspace_info --resume abc"
        );
        assert!(!args.contains(&"-p".to_string()) && !args.contains(&"--replay-user-messages".to_string()));
    }

    #[test]
    fn e413_tools_off_and_subagents_come_before_resume() {
        let mut spec = spec("");
        spec.mcp_config = "{}".to_string();
        spec.allowed_tools = "mcp__bastion".to_string();
        spec.resume = "abc".to_string();
        spec.disallowed_tools = vec!["Bash".to_string(), "WebSearch".to_string()];
        spec.agents_json = r#"{"a":{"description":"d","prompt":"p"}}"#.to_string();
        assert_eq!(
            arguments(&spec)[10..].join(" "),
            "--append-system-prompt start --mcp-config {} --allowedTools mcp__bastion \
             --disallowedTools Bash,WebSearch --agents {\"a\":{\"description\":\"d\",\"prompt\":\"p\"}} --resume abc"
        );
        // None of them: no flag.
        spec.disallowed_tools.clear();
        spec.agents_json.clear();
        let args = arguments(&spec);
        assert!(!args.iter().any(|arg| arg == "--disallowedTools" || arg == "--agents"), "{args:?}");
    }

    /// Card E3010 (CONTRACTS-30.md 4.3): the flags of a thread come right
    /// after the hub's, and a chat that has none starts as before.
    #[test]
    fn e3010_the_flags_of_a_thread_come_right_after_the_hub() {
        let mut spec = spec("");
        spec.mcp_config = "{}".to_string();
        spec.allowed_tools = "mcp__bastion".to_string();
        spec.disallowed_tools = vec!["Bash".to_string()];
        spec.resume = "abc".to_string();
        let before = arguments(&spec);
        spec.thread_flags = ["--setting-sources", "user", "--strict-mcp-config"]
            .iter()
            .map(|flag| flag.to_string())
            .collect();
        assert_eq!(
            arguments(&spec)[10..].join(" "),
            "--append-system-prompt start --mcp-config {} --allowedTools mcp__bastion \
             --setting-sources user --strict-mcp-config --disallowedTools Bash --resume abc"
        );
        spec.thread_flags.clear();
        assert_eq!(arguments(&spec), before);
    }

    #[test]
    fn e1201_the_debug_flags_come_before_resume_and_only_with_a_file() {
        let mut spec = spec("");
        spec.agents_json = "{}".to_string();
        spec.resume = "abc".to_string();
        assert!(!arguments(&spec).iter().any(|arg| arg.starts_with("--debug")));
        spec.debug_file = Some(PathBuf::from("/root/state/chats/c1/claude-4.txt"));
        assert_eq!(
            arguments(&spec)[10..].join(" "),
            "--append-system-prompt start --agents {} --debug=hooks,mcp,startup \
             --debug-file /root/state/chats/c1/claude-4.txt --resume abc"
        );
    }

    /// CONTRACTS-12.md 9.6 (card E1203c): `ASK` says `default`, so the
    /// owner's own `permissions.defaultMode` cannot make the chat run
    /// unasked; `UNSPECIFIED` is `ASK`.
    #[test]
    fn e1203_auto_comes_right_after_the_prompt_tool_and_ask_says_default() {
        let mut spec = spec("");
        spec.model = "sonnet".to_string();
        spec.resume = "abc".to_string();
        let unspecified = arguments(&spec);
        spec.approval_mode = pb::ApprovalMode::Ask;
        let ask = arguments(&spec);
        assert_eq!(unspecified, ask, "UNSPECIFIED is ASK");
        assert_eq!(
            ask[6..].join(" "),
            "--permission-prompt-tool stdio --permission-mode default --model sonnet \
             --append-system-prompt start --resume abc"
        );
        spec.approval_mode = pb::ApprovalMode::Auto;
        let auto = arguments(&spec);
        assert_eq!(
            auto[6..].join(" "),
            "--permission-prompt-tool stdio --permission-mode auto --model sonnet \
             --append-system-prompt start --resume abc"
        );
        assert_eq!(auto.len(), ask.len());
    }

    #[tokio::test]
    async fn e36_lines_go_in_and_come_out_and_the_end_of_stdin_ends_the_process() {
        let (mut process, output) =
            AgentProcess::start(&spec("while read line; do echo \"got $line\"; done; printf last"), "chat").expect("start");
        process.write_line(b"one").await.expect("write");
        process.write_line(b"two").await.expect("write");
        process.stop().await;
        assert_eq!(
            all(output).await,
            [
                Output::Line(b"got one".to_vec()),
                Output::Line(b"got two".to_vec()),
                Output::Line(b"last".to_vec()),
                Output::Exit {
                    code: Some(0),
                    signal: None
                }
            ]
        );
        assert!(process.write_line(b"late").await.is_err());
    }

    #[tokio::test]
    async fn e36_the_config_folder_is_set_or_not_set_at_all() {
        let mut with = spec("echo \"dir=${CLAUDE_CONFIG_DIR-unset}\"");
        with.env = vec![("CLAUDE_CONFIG_DIR".to_string(), "/from/the/caller".to_string())];
        let (_process, output) = AgentProcess::start(&with, "chat").expect("start");
        assert_eq!(all(output).await[0], Output::Line(b"dir=unset".to_vec()), "account a: not set");
        with.config_dir = Some(PathBuf::from("/home/x/.claude-b"));
        let (_process, output) = AgentProcess::start(&with, "chat").expect("start");
        assert_eq!(all(output).await[0], Output::Line(b"dir=/home/x/.claude-b".to_vec()));
    }

    #[tokio::test]
    async fn e36_a_process_that_does_not_end_is_killed_with_its_children() {
        // It ignores the end of stdin and SIGTERM, and has a child.
        let script = "trap '' TERM; sleep 300 & echo $!; while :; do sleep 1; done";
        let (mut process, mut output) = AgentProcess::start(&spec(script), "chat").expect("start");
        let Some(Output::Line(child)) = output.recv().await else {
            panic!("no child ID");
        };
        let child: i32 = String::from_utf8_lossy(&child).trim().parse().expect("a number");
        let started = std::time::Instant::now();
        process.stop().await;
        assert!(started.elapsed() >= AGENT_STOP_WAIT + AGENT_KILL_WAIT);
        assert_eq!(
            all(output).await.last(),
            Some(&Output::Exit {
                code: None,
                signal: Some("KILL".to_string())
            })
        );
        // The child of the script is gone too: the signal went to the group.
        tokio::time::sleep(Duration::from_millis(200)).await;
        let alive = rustix::process::Pid::from_raw(child).is_some_and(|pid| rustix::process::test_kill_process(pid).is_ok());
        assert!(!alive, "the child {child} lives on");
    }

    #[tokio::test]
    async fn e36_a_stderr_line_with_no_end_is_given_at_the_limit_and_the_rest_is_dropped() {
        let (mut agent, stderr) = tokio::io::duplex(1024);
        let (lines, mut got) = mpsc::unbounded_channel();
        let reader = tokio::spawn(stderr_lines(stderr, move |line| {
            let _ = lines.send(line.to_vec());
        }));
        agent.write_all(b"short\n").await.expect("write");
        // Ten times the limit, and no line end yet: the line is given now.
        let long = vec![b'x'; AGENT_STDERR_LINE_MAX * 10];
        agent.write_all(&long).await.expect("write");
        let first = tokio::time::timeout(Duration::from_secs(5), got.recv())
            .await
            .expect("the short line");
        assert_eq!(first.as_deref(), Some(&b"short\n"[..]));
        let cut = tokio::time::timeout(Duration::from_secs(5), got.recv())
            .await
            .expect("a line with no end is not kept until its end");
        assert_eq!(cut.map(|line| line.len()), Some(AGENT_STDERR_LINE_MAX));
        // The rest of that line is dropped, and the next line comes.
        agent.write_all(b"rest\nnext").await.expect("write");
        drop(agent);
        reader.await.expect("reader");
        assert_eq!(got.recv().await.as_deref(), Some(&b"next"[..]));
        assert_eq!(got.recv().await, None);
    }

    fn alive(pid: i32) -> bool {
        rustix::process::Pid::from_raw(pid).is_some_and(|pid| rustix::process::test_kill_process(pid).is_ok())
    }

    async fn first_number(output: &mut mpsc::Receiver<Output>) -> i32 {
        let Some(Output::Line(line)) = output.recv().await else {
            panic!("no process ID");
        };
        String::from_utf8_lossy(&line).trim().parse().expect("a number")
    }

    #[tokio::test]
    async fn e36_the_end_is_reported_when_a_process_outside_the_group_holds_stdout() {
        // A session of its own: no signal to the group reaches it, and it
        // holds the stdout of the agent open.
        let script = "perl -MPOSIX -e 'setsid(); sleep 60' & echo $!; exit 4";
        let (mut process, mut output) = AgentProcess::start(&spec(script), "chat").expect("start");
        let holder = first_number(&mut output).await;
        let started = std::time::Instant::now();
        let exit = tokio::time::timeout(Duration::from_secs(20), output.recv()).await;
        let _ = rustix::process::kill_process(
            rustix::process::Pid::from_raw(holder).expect("a process ID"),
            rustix::process::Signal::KILL,
        );
        assert_eq!(
            exit.expect("the end of the agent is reported while its stdout is still open"),
            Some(Output::Exit {
                code: Some(4),
                signal: None
            })
        );
        assert!(started.elapsed() < bastion_core::limits::TOOL_DRAIN + Duration::from_secs(3));
        // A stop after the end returns at once.
        tokio::time::timeout(Duration::from_secs(1), process.stop()).await.expect("stop");
    }

    #[tokio::test]
    async fn e36_a_stop_ends_the_group_of_a_leader_that_ended_by_itself() {
        // The agent ends at the end of its stdin. Its background command
        // holds no pipe, and nothing tells it to end.
        let script = "sleep 300 > /dev/null 2>&1 & echo $!; cat > /dev/null";
        let (mut process, mut output) = AgentProcess::start(&spec(script), "chat").expect("start");
        let background = first_number(&mut output).await;
        process.stop().await;
        assert_eq!(
            all(output).await.last(),
            Some(&Output::Exit {
                code: Some(0),
                signal: None
            })
        );
        tokio::time::sleep(Duration::from_millis(200)).await;
        let lives = alive(background);
        if lives {
            let _ = rustix::process::kill_process(
                rustix::process::Pid::from_raw(background).expect("a process ID"),
                rustix::process::Signal::KILL,
            );
        }
        assert!(!lives, "the background command {background} of the agent lives on after the stop");
    }

    #[tokio::test]
    async fn e36_a_stop_kills_a_member_of_the_group_that_ignores_sigterm() {
        // The background shell says its process ID itself, after its trap is
        // set: a stop that comes before the trap ends it at SIGTERM.
        let script = "sh -c 'trap \"\" TERM; echo $$; exec > /dev/null 2>&1; while :; do sleep 1; done' & cat > /dev/null";
        let (mut process, mut output) = AgentProcess::start(&spec(script), "chat").expect("start");
        let background = first_number(&mut output).await;
        let started = std::time::Instant::now();
        process.stop().await;
        let waited = started.elapsed();
        tokio::time::sleep(Duration::from_millis(200)).await;
        let lives = alive(background);
        if lives {
            let _ = rustix::process::kill_process(
                rustix::process::Pid::from_raw(background).expect("a process ID"),
                rustix::process::Signal::KILL,
            );
        }
        assert!(!lives, "the background command {background} of the agent lives on after the stop");
        assert!(waited >= AGENT_KILL_WAIT, "SIGKILL comes after the wait");
    }

    /// CONTRACTS-5.md 5.10: a kill ends the group at once. The agent writes
    /// a marker at the end of its stdin and at `SIGTERM`, as a Claude runs
    /// its `SessionEnd` hooks there: none is written, and its child ends
    /// with it.
    #[tokio::test]
    async fn e66_a_kill_ends_the_group_with_no_end_of_stdin_and_no_sigterm() {
        let dir = tempfile::tempdir().expect("temp dir");
        let marker = dir.path().join("marker");
        let script = format!(
            "trap 'touch {m}; exit 0' TERM; sleep 300 > /dev/null 2>&1 & echo $!; cat > /dev/null; touch {m}",
            m = marker.display()
        );
        let (mut process, mut output) = AgentProcess::start(&spec(&script), "chat").expect("start");
        let child = first_number(&mut output).await;
        let started = std::time::Instant::now();
        process.kill();
        assert_eq!(
            all(output).await.last(),
            Some(&Output::Exit {
                code: None,
                signal: Some("KILL".to_string())
            })
        );
        assert!(started.elapsed() < AGENT_STOP_WAIT, "no wait for the agent to end by itself");
        assert!(process.write_line(b"late").await.is_err(), "stdin is closed");
        tokio::time::sleep(Duration::from_millis(200)).await;
        let lives = alive(child);
        if lives {
            let _ = rustix::process::kill_process(
                rustix::process::Pid::from_raw(child).expect("a process ID"),
                rustix::process::Signal::KILL,
            );
        }
        assert!(!lives, "the child {child} lives on after the kill");
        assert!(!marker.exists(), "the agent ran its own end");
    }

    /// `AGENT_STOP_WAIT` is 5 seconds: this test takes two times that.
    #[tokio::test]
    async fn e36_a_line_for_an_agent_that_does_not_read_is_reported_and_holds_nobody() {
        let (mut process, mut output) = AgentProcess::start(&spec("exec sleep 300"), "chat").expect("start");
        // More than a pipe holds.
        let line = vec![b'x'; 4 * 1024 * 1024];
        let started = std::time::Instant::now();
        tokio::time::timeout(Duration::from_secs(1), process.write_line(&line))
            .await
            .expect("a write does not wait for the agent")
            .expect("the line is taken");
        let told = tokio::time::timeout(AGENT_STOP_WAIT + Duration::from_secs(3), output.recv()).await;
        process.stop().await;
        assert_eq!(told.expect("a line that is not written is reported"), Some(Output::NotWritten));
        assert!(started.elapsed() >= AGENT_STOP_WAIT);
        assert!(process.write_line(b"late").await.is_err());
    }

    #[tokio::test]
    async fn e36_a_program_that_is_not_there_is_an_error() {
        let mut none = spec("");
        none.program = vec!["/no/such/claude".to_string()];
        let Err(error) = AgentProcess::start(&none, "chat") else {
            panic!("it started");
        };
        assert_eq!(error.code, ErrorCode::SpawnFailed);
    }

    #[tokio::test]
    async fn e36_a_line_above_the_limit_is_dropped_and_the_next_line_comes() {
        let (lines, mut output) = mpsc::channel(8);
        let mut data = vec![b'x'; JOURNAL_RECORD_MAX_BYTES + 10];
        data.extend_from_slice(b"\nnext\n");
        let reader = tokio::spawn(async move { read_lines(&data[..], &lines).await });
        // Not `assert_eq`: a failure would print 64 MiB.
        assert!(matches!(output.recv().await, Some(Output::TooLong)));
        assert!(matches!(output.recv().await, Some(Output::Line(line)) if line == b"next"));
        reader.await.expect("reader");
    }
}
