//! Card E1101. The three tools of the voice agent, run on the host in its
//! own database (CONTRACTS-11.md section 4). Their names, arguments and
//! answers are those of `deploy/voice-agent/agent.json` and of version 1
//! (`VoiceTools.swift`, CONTRACTS-10.md 5.6), so the agent and its prompt
//! do not change. No argument and no answer goes to the log.
//!
//! Card EV1 adds four: `save_feedback` (a row of part 10's `feedback`),
//! `web_search` (a run of Claude Code on the host, on the owner's
//! subscription), and `find_todos` and `read_todo` (the owner's to-do file
//! of a project as GitHub has it, `talk_todos.rs`). The last three wait on a
//! process or the network: they run beside the reader of the talk
//! (`runs_apart`), not in its store worker.
//!
//! Card EV2: `find_todos` becomes `list_todos` (every title, for the agent
//! to pick by meaning), and `add_todo` and `change_todo` change the to-do
//! file through a pull request that a chat on the host opens
//! (`talk_todo_pr.rs`), only right after the owner's yes. They run beside
//! the reader too.

use std::path::Path;
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_agent::decode::AgentKind;
use bastion_agent::hub;
use bastion_core::limits::{
    IDEA_TEXT_MAX_BYTES, IDEA_TITLE_MAX_BYTES, PROMPT_TEXT_MAX_BYTES, VOICE_WEB_SEARCH_ANSWER_MAX_BYTES, VOICE_WEB_SEARCH_TIMEOUT,
    VOICE_WEB_SEARCH_TURNS,
};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::{WorkspaceState, WorkspaceStep};
use bastion_store::ProjectRow;
use bastion_store::ideas::FoundIdea;
use serde_json::{Map, Value};
use tokio::io::AsyncReadExt;

use crate::chats::claude_program;
use crate::engine::{Engine, now_ms};
use crate::helpers::lock;
use crate::helpers::{Group, drain};
use crate::push::{Dot, host_dot};
use crate::talk_todo_pr::{self, NEED_YES, TodoChange};
use crate::talk_todos::{self, Scratch, base_branch};
use crate::voice_local::is_claude_limit_text;

/// `find_ideas` gives the first this many characters of the summary or
/// body of each idea (CONTRACTS-10.md 5.6).
const FOUND_TEXT_MAX: usize = 200;

/// The tools that run beside the reader of the talk (cards EV1, EV2).
const APART: [&str; 5] = [WEB_SEARCH, "list_todos", "read_todo", "add_todo", "change_todo"];

/// The tools that need the owner's yes right before their call (card EV2).
const NEED_A_YES: [&str; 2] = ["add_todo", "change_todo"];

/// `agent` of a feedback of the voice agent.
const FEEDBACK_AGENT: &str = "voice";

/// `model` of a feedback of the voice agent: the engine does not know the
/// model that ElevenLabs runs for it.
const FEEDBACK_MODEL: &str = "elevenlabs";

/// The model of `web_search`: quick, and enough to read search results.
/// Its full ID, not the alias `haiku`, which each version of Claude Code
/// maps to its own model (card EV2).
const SEARCH_MODEL: &str = "claude-haiku-5-5";

/// The only tool of the run of `web_search`. Not `WebFetch`: a page that
/// a search found could steer a later search into fetching an address that
/// carries what the agent heard (the to-do file), so the run only searches.
const SEARCH_TOOLS: &str = "WebSearch";

/// The tool that runs one at a time in a talk (`talk.rs`).
pub(crate) const WEB_SEARCH: &str = "web_search";

/// The answer to a `web_search` while another one runs.
pub(crate) const SEARCH_RUNNING: &str = "A search is already running; wait for it.";

/// What the agent hears when a search did not end well.
const SEARCH_FAILED: &str = "The web search failed.";

/// What a tool answers: the text that the agent reads, whether it is an
/// error, and the idea that `save_idea` saved, for the phone.
pub(crate) struct ToolAnswer {
    pub(crate) text: String,
    pub(crate) is_error: bool,
    pub(crate) saved: Option<pb::Idea>,
}

impl ToolAnswer {
    fn text(text: impl Into<String>) -> ToolAnswer {
        ToolAnswer {
            text: text.into(),
            is_error: false,
            saved: None,
        }
    }

    fn error(text: impl Into<String>) -> ToolAnswer {
        ToolAnswer {
            is_error: true,
            ..ToolAnswer::text(text)
        }
    }
}

impl Engine {
    /// One `client_tool_call` of a part of the talk `talk_id`, started by
    /// the device `device_id`.
    pub(crate) fn talk_tool(&self, name: &str, arguments: &Map<String, Value>, talk_id: &str, device_id: &str) -> ToolAnswer {
        match name {
            "save_idea" => self.save_said_idea(arguments, talk_id, device_id),
            "find_ideas" => self.find_said_ideas(arguments),
            "workspaces_status" => ToolAnswer::text(self.workspaces_status()),
            "save_feedback" => self.save_said_feedback(arguments, talk_id),
            _ => ToolAnswer::error(format!("The host has no tool named {name}.")),
        }
    }

    /// One `client_tool_call` of a tool that `runs_apart`, of the talk
    /// `talk_id`: in a task of its own beside the reader of the talk.
    /// `reply`: the owner's newest line when it is the newest line of the
    /// part, as the reader had it when the call came.
    pub(crate) async fn talk_tool_apart(
        &self,
        name: &str,
        arguments: &Map<String, Value>,
        talk_id: &str,
        reply: Option<&str>,
    ) -> ToolAnswer {
        match name {
            WEB_SEARCH => self.web_search(arguments).await,
            "list_todos" => self.list_todos(arguments).await,
            "read_todo" => self.read_todo(arguments).await,
            "add_todo" => self.add_todo(arguments, talk_id, reply).await,
            "change_todo" => self.change_todo(arguments, talk_id, reply).await,
            _ => ToolAnswer::error(format!("The host has no tool named {name}.")),
        }
    }

    /// `save_feedback { kind, title, details }`: the checks of the hub tool
    /// `send_feedback` (CONTRACTS-10.md section 3), then a row of `feedback`
    /// in state `new` with the talk as its chat, no workspace and no
    /// project, the agent `voice`. At most `FEEDBACK_PER_HOUR` for a talk.
    fn save_said_feedback(&self, arguments: &Map<String, Value>, talk_id: &str) -> ToolAnswer {
        let asked = match hub::feedback_arguments(&Value::Object(arguments.clone())) {
            Ok(asked) => asked,
            Err(reason) => return ToolAnswer::error(reason),
        };
        let feedback = voice_feedback(talk_id, asked.kind, asked.title, asked.details);
        match self.store(|s| s.add_feedback(&feedback)) {
            Ok(true) => ToolAnswer::text("Feedback saved."),
            Ok(false) => ToolAnswer::error("Too much feedback from this talk. Try again in an hour."),
            Err(error) => {
                tracing::error!(talk_id, %error, "a feedback of a talk was not saved");
                ToolAnswer::error("The feedback was not saved.")
            }
        }
    }

    /// `web_search { query }`: one run of Claude Code on the host, on the
    /// owner's subscription, in an empty folder of its own, with the tool
    /// `WebSearch` only, killed after `VOICE_WEB_SEARCH_TIMEOUT`. The answer is
    /// made for the ear and cut at `VOICE_WEB_SEARCH_ANSWER_MAX_BYTES`.
    async fn web_search(&self, arguments: &Map<String, Value>) -> ToolAnswer {
        let query = match text(arguments, "query") {
            Ok(query) => query.trim(),
            Err(reason) => return ToolAnswer::error(reason),
        };
        if query.is_empty() {
            return ToolAnswer::error("Say what to search for.");
        }
        // `claude_program` reads the settings file.
        let paths = self.paths().clone();
        let program = match tokio::task::spawn_blocking(move || claude_program(&paths)).await {
            Ok(Ok(program)) => program,
            Ok(Err(error)) => {
                tracing::warn!(%error, "no web search for the voice agent");
                return ToolAnswer::error("Web search is not available: Claude Code is not installed on the host.");
            }
            Err(error) => {
                tracing::error!(%error, "the program of a web search was not found");
                return ToolAnswer::error(SEARCH_FAILED);
            }
        };
        let accounts = self
            .store_blocking(|e| Ok(e.host_account_choices(AgentKind::Claude)))
            .await
            .unwrap_or_else(|_| vec![("a".to_string(), None)]);
        for (index, (account, config_dir)) in accounts.iter().enumerate() {
            let folder = match self.tmp_folder() {
                Ok(tmp) => Scratch(tmp.join(format!("voice-search-{}", new_id()))),
                Err(error) => {
                    tracing::error!(%error, "no folder for a web search");
                    return ToolAnswer::error(SEARCH_FAILED);
                }
            };
            match search_web_account(
                Path::new(&program),
                query,
                &folder.0,
                VOICE_WEB_SEARCH_TIMEOUT,
                config_dir.as_deref(),
            )
            .await
            {
                Searched::Answer(answer) => return ToolAnswer::text(answer),
                Searched::Nothing => return ToolAnswer::text("The web search found no answer."),
                Searched::TimedOut => {
                    return ToolAnswer::error(format!(
                        "The web search took more than {} seconds and was stopped.",
                        VOICE_WEB_SEARCH_TIMEOUT.as_secs()
                    ));
                }
                Searched::Failed(cause) => {
                    if is_claude_limit_text(&cause, false) {
                        let acct = account.clone();
                        let _ = self
                            .store_blocking(move |e| {
                                e.record_voice_limit(AgentKind::Claude, &acct, "", None);
                                Ok(())
                            })
                            .await;
                        if index + 1 < accounts.len() {
                            tracing::warn!(account = %account, "voice web search hit a usage limit; trying next account");
                            continue;
                        }
                    }
                    tracing::warn!(cause, "a web search of the voice agent failed");
                    return ToolAnswer::error(SEARCH_FAILED);
                }
            }
        }
        ToolAnswer::error(SEARCH_FAILED)
    }

    /// `list_todos { project }` (card EV2): every section of the project's
    /// to-do file, its number and title (`talk_todos::list`).
    async fn list_todos(&self, arguments: &Map<String, Value>) -> ToolAnswer {
        let project = match optional_text(arguments, "project") {
            Ok(project) => project,
            Err(reason) => return ToolAnswer::error(reason),
        };
        match self.todo_file(project).await {
            // About a megabyte to read: off the runtime.
            Ok((_, file)) => match tokio::task::spawn_blocking(move || talk_todos::list(&file)).await {
                Ok(listed) => ToolAnswer::text(listed),
                Err(error) => {
                    tracing::error!(%error, "a list of the to-do file ended badly");
                    ToolAnswer::error("The to-do file could not be read.")
                }
            },
            Err(answer) => ToolAnswer::error(answer),
        }
    }

    /// `read_todo { project, section }`: one section of the project's to-do
    /// file, or one part of it (`talk_todos::read`).
    async fn read_todo(&self, arguments: &Map<String, Value>) -> ToolAnswer {
        let (project, section) = match (optional_text(arguments, "project"), section_argument(arguments)) {
            (Ok(project), Ok(section)) => (project, section),
            (Err(reason), _) | (_, Err(reason)) => return ToolAnswer::error(reason),
        };
        match self.todo_file(project).await {
            Ok((_, file)) => match tokio::task::spawn_blocking(move || talk_todos::read(&file, &section)).await {
                Ok(Ok(text)) => ToolAnswer::text(text),
                Ok(Err(answer)) => ToolAnswer::error(answer),
                Err(error) => {
                    tracing::error!(%error, "a read of the to-do file ended badly");
                    ToolAnswer::error("The to-do file could not be read.")
                }
            },
            Err(answer) => ToolAnswer::error(answer),
        }
    }

    /// `add_todo { project, title, what }` (card EV2): a new section of the
    /// project's to-do file, through a pull request that a new workspace and
    /// its chat open on the host (`talk_todo_pr.rs`). Only when `reply`, the
    /// owner's newest line, is his yes (`talk_todo_pr::is_yes`). The project
    /// is named as for the other to-do tools, and must have the file.
    async fn add_todo(&self, arguments: &Map<String, Value>, talk_id: &str, reply: Option<&str>) -> ToolAnswer {
        let Some(reply) = reply.filter(|reply| talk_todo_pr::is_yes(reply)) else {
            return ToolAnswer::error(NEED_YES);
        };
        let asked = (
            optional_text(arguments, "project"),
            text(arguments, "title"),
            text(arguments, "what"),
        );
        let (project, title, what) = match asked {
            (Ok(project), Ok(title), Ok(what)) => (project, title, what),
            (Err(reason), ..) | (_, Err(reason), _) | (.., Err(reason)) => return ToolAnswer::error(reason),
        };
        if title.trim().is_empty() || what.trim().is_empty() {
            return ToolAnswer::error("Say the title of the to-do and what it is.");
        }
        match self.todo_file(project).await {
            Ok((project, _)) => self.todo_change(&project, &TodoChange::Add { title, what }, talk_id, reply).await,
            Err(answer) => ToolAnswer::error(answer),
        }
    }

    /// `change_todo { project, section, change }` (card EV2): a change of
    /// one section (or part) of the project's to-do file, which it must
    /// have, through a pull request as `add_todo`, also only after his yes.
    async fn change_todo(&self, arguments: &Map<String, Value>, talk_id: &str, reply: Option<&str>) -> ToolAnswer {
        let Some(reply) = reply.filter(|reply| talk_todo_pr::is_yes(reply)) else {
            return ToolAnswer::error(NEED_YES);
        };
        let asked = (
            optional_text(arguments, "project"),
            section_argument(arguments),
            text(arguments, "change"),
        );
        let (project, section, change) = match asked {
            (Ok(project), Ok(section), Ok(change)) => (project, section, change),
            (Err(reason), ..) | (_, Err(reason), _) | (.., Err(reason)) => return ToolAnswer::error(reason),
        };
        if change.trim().is_empty() {
            return ToolAnswer::error("Say what to change in that to-do.");
        }
        let (project, file) = match self.todo_file(project).await {
            Ok(found) => found,
            Err(answer) => return ToolAnswer::error(answer),
        };
        let number = match tokio::task::spawn_blocking(move || talk_todos::section_number(&file, &section)).await {
            Ok(Ok(number)) => number,
            Ok(Err(answer)) => return ToolAnswer::error(answer),
            Err(error) => {
                tracing::error!(%error, "a look at the to-do file ended badly");
                return ToolAnswer::error("The to-do file could not be read.");
            }
        };
        let change = TodoChange::Change { section: &number, change };
        self.todo_change(&project, &change, talk_id, reply).await
    }

    /// The start of a change of `add_todo` or `change_todo`: its chat's
    /// first message, with the owner's `reply`, then the workspace
    /// (`Engine::start_todo_change`).
    async fn todo_change(&self, project: &ProjectRow, change: &TodoChange<'_>, talk_id: &str, reply: &str) -> ToolAnswer {
        let prompt = talk_todo_pr::chat_prompt(change, talk_id, &base_branch(project), reply);
        if prompt.len() > PROMPT_TEXT_MAX_BYTES {
            return ToolAnswer::error("That is too long for one to-do. Say it in fewer words.");
        }
        match self.start_todo_change(project, change.subject(), prompt, talk_id).await {
            Ok(started) => ToolAnswer::text(started),
            Err(answer) => ToolAnswer::error(answer),
        }
    }

    /// `save_idea { title, body, summary }`: the checks of `save_idea`
    /// (CONTRACTS-10.md 2.2) on the three texts, then a new idea of `voice`
    /// with no transcript and its talk. `saved` is the idea for the phone.
    fn save_said_idea(&self, arguments: &Map<String, Value>, talk_id: &str, device_id: &str) -> ToolAnswer {
        let texts = (text(arguments, "title"), text(arguments, "body"), text(arguments, "summary"));
        let (title, body, summary) = match texts {
            (Ok(title), Ok(body), Ok(summary)) => (title.trim(), body, summary),
            (Err(reason), ..) | (_, Err(reason), _) | (.., Err(reason)) => return ToolAnswer::error(reason),
        };
        if title.is_empty() {
            return ToolAnswer::error("An idea needs a title.");
        }
        let too_long = |what: &str, max: usize| ToolAnswer::error(format!("The {what} is longer than {max} bytes."));
        if title.len() > IDEA_TITLE_MAX_BYTES {
            return too_long("title", IDEA_TITLE_MAX_BYTES);
        }
        if body.len() > IDEA_TEXT_MAX_BYTES {
            return too_long("body", IDEA_TEXT_MAX_BYTES);
        }
        if summary.len() > IDEA_TEXT_MAX_BYTES {
            return too_long("summary", IDEA_TEXT_MAX_BYTES);
        }
        let now = now_ms();
        let idea = pb::Idea {
            idea_id: new_id(),
            title: title.to_string(),
            body: body.to_string(),
            summary: summary.to_string(),
            transcript: String::new(),
            source: "voice".to_string(),
            created_ms: i64::try_from(now).unwrap_or(i64::MAX),
            device_id: device_id.to_string(),
            talk_id: talk_id.to_string(),
            // Part 15: a voice idea has no edit, no link and no photo yet.
            ..Default::default()
        };
        match self.store(|s| s.save_idea(&idea, now)) {
            Ok(mut saved) => {
                // The store reads the talk in as its transcript: the phone gets none.
                saved.transcript.clear();
                ToolAnswer {
                    saved: Some(saved),
                    ..ToolAnswer::text("Saved.")
                }
            }
            Err(error) => {
                tracing::error!(talk_id, %error, "an idea of a talk was not saved");
                ToolAnswer::error("The idea was not saved.")
            }
        }
    }

    /// `find_ideas { query }`: one line for each idea that the store finds,
    /// `<date>: <title>. <summary, else body, its first 200 characters>`,
    /// or `No idea matches.`.
    fn find_said_ideas(&self, arguments: &Map<String, Value>) -> ToolAnswer {
        let query = match text(arguments, "query") {
            Ok(query) => query,
            Err(reason) => return ToolAnswer::error(reason),
        };
        let now = i64::try_from(now_ms()).unwrap_or(i64::MAX);
        match self.store(|s| s.find_ideas(query, now)) {
            Ok(found) if found.is_empty() => ToolAnswer::text("No idea matches."),
            Ok(found) => ToolAnswer::text(found.iter().map(found_line).collect::<Vec<_>>().join("\n")),
            Err(error) => {
                tracing::error!(%error, "the ideas could not be read for the voice agent");
                ToolAnswer::error("The ideas could not be read.")
            }
        }
    }

    /// `workspaces_status {}`: the lines of `VoiceTools.status` of version 1
    /// for this host, from the engine's own workspaces and the host dot of
    /// each chat (CONTRACTS-7.md 7.1). Every workspace but an archived one
    /// and one that is being restored, as the apps list them.
    fn workspaces_status(&self) -> String {
        // A look at the `host` snapshot that changes nothing and sends no event.
        let mut seen = None;
        self.registry().publish(|snapshot| {
            seen = Some((snapshot.workspaces.clone(), snapshot.projects.clone(), snapshot.chats.clone()));
            None
        });
        let (workspaces, projects, chats) = seen.unwrap_or_default();
        let lines: Vec<String> = workspaces
            .iter()
            .filter(|space| space.state != WorkspaceState::Archived as i32 && space.state != WorkspaceState::Restoring as i32)
            .map(|space| {
                let mut line = space.name.clone();
                let project = projects.iter().find(|project| project.project_id == space.project_id);
                if let Some(project) = project.filter(|project| !project.name.is_empty()) {
                    line.push_str(&format!(", project {}", project.name));
                }
                let its: Vec<&pb::Chat> = chats.iter().filter(|chat| chat.workspace_id == space.workspace_id).collect();
                format!("{line}: {}.", doing(space, &its))
            })
            .collect();
        match lines.is_empty() {
            true => "No workspaces.".to_string(),
            false => lines.join("\n"),
        }
    }
}

/// A row of `feedback` of the voice agent in the talk `talk_id`: state
/// `new`, the talk as its chat, no workspace and no project.
pub(crate) fn voice_feedback(talk_id: &str, kind: pb::FeedbackKind, title: String, details: String) -> pb::Feedback {
    pb::Feedback {
        feedback_id: new_id(),
        kind: kind as i32,
        title,
        details,
        state: pb::FeedbackState::New as i32,
        chat_id: talk_id.to_string(),
        workspace_id: String::new(),
        project_id: String::new(),
        agent: FEEDBACK_AGENT.to_string(),
        model: FEEDBACK_MODEL.to_string(),
        created_ms: i64::try_from(now_ms()).unwrap_or(i64::MAX),
    }
}

/// True for a tool that starts only with the owner's yes right before its
/// call, which it uses up (card EV2).
pub(crate) fn needs_yes(name: &str) -> bool {
    NEED_A_YES.contains(&name)
}

/// True for a tool that runs beside the reader of the talk, in a task of
/// its own: it waits on a process or the network (card EV1).
pub(crate) fn runs_apart(name: &str) -> bool {
    APART.contains(&name)
}

/// How one run of `web_search` ended.
#[derive(Debug, PartialEq)]
enum Searched {
    Answer(String),
    /// It ended well and said nothing.
    Nothing,
    TimedOut,
    /// The cause, for the log.
    Failed(String),
}

/// What the run of `web_search` is asked. The query comes after the fixed
/// text, so the argument never starts with `-`.
fn search_prompt(query: &str) -> String {
    format!(
        "Search the web, then answer this question for someone who hears your answer read aloud while he walks: {query}\n\n\
         Answer in two to four short spoken sentences of plain text. No URLs, no links, no markdown, no lists, no emoji. \
         When you report news, say its date. When you find nothing reliable, say so in one sentence. \
         Write only the answer: no preamble and no list of sources."
    )
}

/// What a pipe gave: shared with its reader, so that a reader that is
/// stopped loses nothing of what it read (as `tools::run`).
type Kept = Arc<Mutex<Vec<u8>>>;

/// Reads a pipe to its end into `kept`. A read that fails keeps what came,
/// and its cause goes to the log.
async fn read_into(pipe: Option<impl tokio::io::AsyncRead + Unpin>, kept: Kept) {
    let Some(mut pipe) = pipe else { return };
    let mut buf = [0u8; 8192];
    loop {
        match pipe.read(&mut buf).await {
            Ok(0) => break,
            Ok(n) => lock(&kept).extend_from_slice(&buf[..n]),
            Err(error) => {
                tracing::warn!(%error, "the output of a web search could not be read to its end");
                break;
            }
        }
    }
}

fn taken(kept: &Kept) -> Vec<u8> {
    std::mem::take(&mut *lock(kept))
}

/// One run of `program` (Claude Code) for `web_search`, in the new empty
/// folder `folder`, as a chat runs it (`AgentProcess::start`): the engine's
/// environment without the settings of an agent that started the engine,
/// and the default account. Its own process group, killed at `wait`, and
/// when the task of the run stops. As `tools::run`, its pipes get
/// `TOOL_DRAIN` after it ends: what it left behind that holds them open is
/// killed then, and does not hold up the answer.
#[cfg_attr(not(test), allow(dead_code))]
async fn search_web(program: &Path, query: &str, folder: &Path, wait: Duration) -> Searched {
    search_web_account(program, query, folder, wait, None).await
}

async fn search_web_account(program: &Path, query: &str, folder: &Path, wait: Duration, config_dir: Option<&Path>) -> Searched {
    if let Err(error) = tokio::fs::create_dir_all(folder).await {
        return Searched::Failed(format!("its folder could not be made: {error}"));
    }
    let turns = VOICE_WEB_SEARCH_TURNS.to_string();
    let mut command = tokio::process::Command::new(program);
    command
        .arg("-p")
        .arg(search_prompt(query))
        .args(["--model", SEARCH_MODEL])
        .args(["--tools", SEARCH_TOOLS, "--allowedTools", SEARCH_TOOLS])
        .args(["--max-turns", &turns, "--output-format", "text"])
        // No MCP server, no settings or hooks of the owner, no session kept.
        .args(["--strict-mcp-config", "--setting-sources", "", "--no-session-persistence"])
        .current_dir(folder)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .kill_on_drop(true);
    match config_dir {
        Some(dir) => {
            command.env("CLAUDE_CONFIG_DIR", dir);
        }
        None => {
            command.env_remove("CLAUDE_CONFIG_DIR");
        }
    }
    for (name, _) in std::env::vars_os() {
        let text = name.to_string_lossy();
        if text == "CLAUDECODE" || text.starts_with("CLAUDE_CODE_") {
            command.env_remove(&name);
        }
    }
    let mut child = match command.spawn() {
        Ok(child) => child,
        Err(error) => return Searched::Failed(format!("claude did not start: {error}")),
    };
    // Dropped in the other order: the readers stop, then the group is
    // killed while `child` is not reaped yet, so its ID is not taken again.
    let mut group = Group::of(&child);
    let (said, told) = (Kept::default(), Kept::default());
    // Both pipes are read while it runs: a full pipe would stop it.
    let mut readers = tokio::task::JoinSet::new();
    readers.spawn(read_into(child.stdout.take(), said.clone()));
    readers.spawn(read_into(child.stderr.take(), told.clone()));
    let status = match tokio::time::timeout(wait, child.wait()).await {
        Ok(Ok(status)) => status,
        Ok(Err(error)) => return Searched::Failed(format!("claude could not be waited for: {error}")),
        Err(_) => {
            group.kill();
            return Searched::TimedOut;
        }
    };
    match drain(&mut readers).await {
        // Nothing of the group holds the pipes: the group may be gone and its ID free.
        true => group.ended(),
        false => group.kill(),
    }
    let (said, told) = (taken(&said), taken(&told));
    let said = String::from_utf8_lossy(&said);
    let said = said.trim();
    if !status.success() {
        // The last line of stderr, else an error line of stdout: never the answer.
        let stderr = String::from_utf8_lossy(&told);
        let last = stderr.trim().lines().last().filter(|line| !line.is_empty());
        let last = last.or_else(|| {
            said.lines()
                .last()
                .filter(|line| line.starts_with("Error") || is_claude_limit_text(line, false))
        });
        let last = last.unwrap_or("");
        return Searched::Failed(format!("claude ended with {status}: {}", &last[..last.floor_char_boundary(200)]));
    }
    match said.is_empty() {
        true => Searched::Nothing,
        false => Searched::Answer(
            said[..said.floor_char_boundary(VOICE_WEB_SEARCH_ANSWER_MAX_BYTES)]
                .trim_end()
                .to_string(),
        ),
    }
}

/// The argument `section` of the to-do tools: a text, or a number taken as
/// the text it is (19.6 is "19.6").
fn section_argument(arguments: &Map<String, Value>) -> Result<String, String> {
    match arguments.get("section") {
        Some(Value::String(section)) => Ok(section.clone()),
        Some(Value::Number(number)) => Ok(number.to_string()),
        _ => Err("The argument section is missing or is not a text.".to_string()),
    }
}

/// An argument that may be missing: then it is empty.
fn optional_text<'a>(arguments: &'a Map<String, Value>, name: &str) -> Result<&'a str, String> {
    match arguments.get(name) {
        None | Some(Value::Null) => Ok(""),
        Some(Value::String(text)) => Ok(text),
        Some(_) => Err(format!("The argument {name} is not a text.")),
    }
}

/// An argument that must be a text.
fn text<'a>(arguments: &'a Map<String, Value>, name: &str) -> Result<&'a str, String> {
    arguments
        .get(name)
        .and_then(Value::as_str)
        .ok_or_else(|| format!("The argument {name} is missing or is not a text."))
}

/// One line of `find_ideas`, as `VoiceTools.line` of version 1: no second
/// stop after a title that ends with one, and the lines of the text joined.
fn found_line(found: &FoundIdea) -> String {
    let title = found.idea.title.trim();
    let stop = if title.ends_with(['.', '!', '?']) { "" } else { "." };
    let text = match found.idea.summary.is_empty() {
        true => &found.idea.body,
        false => &found.idea.summary,
    };
    let text = text
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join(" ");
    let cut: String = text.chars().take(FOUND_TEXT_MAX).collect();
    match cut.is_empty() {
        true => format!("{}: {title}{stop}", found.date),
        false => format!("{}: {title}{stop} {cut}", found.date),
    }
}

/// What a workspace does, as `VoiceTools.doing` of version 1: its move, its
/// setup, or the counts of its chats by their host dot, in the order
/// waiting, working, failed, done.
fn doing(space: &pb::Workspace, chats: &[&pb::Chat]) -> String {
    let state = space.state;
    if state == WorkspaceState::Moving as i32 {
        return "moving".to_string();
    }
    if state == WorkspaceState::Moved as i32 {
        return "moved".to_string();
    }
    if state == WorkspaceState::Creating as i32 {
        return format!("being set up ({})", step_text(space.step));
    }
    if state == WorkspaceState::Failed as i32 {
        return match space
            .error
            .as_ref()
            .map(|error| error.message.as_str())
            .filter(|message| !message.is_empty())
        {
            Some(message) => format!("its setup failed: {message}"),
            None => "its setup failed".to_string(),
        };
    }
    if chats.is_empty() {
        return "no chat yet".to_string();
    }
    // The host does not keep whether the last turn of a chat failed outside
    // the task of push, so a chat that is not working nor waiting is done.
    let words: Vec<&str> = chats.iter().map(|chat| word(host_dot(chat, false))).collect();
    ["waiting for the owner", "working", "failed", "done"]
        .into_iter()
        .filter_map(|wanted| {
            let count = words.iter().filter(|word| **word == wanted).count();
            (count > 0).then(|| format!("{count} {} {wanted}", if count == 1 { "chat" } else { "chats" }))
        })
        .collect::<Vec<_>>()
        .join(", ")
}

/// The word of a dot (CONTRACTS-10.md 5.6).
fn word(dot: Dot) -> &'static str {
    match dot {
        Dot::NeedsYou => "waiting for the owner",
        Dot::Working => "working",
        Dot::Error => "failed",
        Dot::Unread | Dot::Idle => "done",
    }
}

/// A step of a setup for people, in lower case (`WorkspaceList.stepText`).
fn step_text(step: i32) -> &'static str {
    match WorkspaceStep::try_from(step) {
        Ok(WorkspaceStep::Name) => "picking a name",
        Ok(WorkspaceStep::Worktree) => "making the worktree",
        Ok(WorkspaceStep::Copy) => "copying files",
        Ok(WorkspaceStep::Shared) => "linking shared folders",
        Ok(WorkspaceStep::Context) => "making .context",
        Ok(WorkspaceStep::Ports) => "taking ports",
        Ok(WorkspaceStep::Setup) => "starting setup",
        _ => "working",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(title: &str, body: &str, summary: &str) -> FoundIdea {
        FoundIdea {
            idea: pb::Idea {
                title: title.into(),
                body: body.into(),
                summary: summary.into(),
                ..Default::default()
            },
            date: "Today at 14:05".into(),
        }
    }

    #[test]
    fn e1101_a_found_line_is_as_in_version_1() {
        assert_eq!(found_line(&found("Walk app", "", "")), "Today at 14:05: Walk app.");
        assert_eq!(found_line(&found("Walk app!", "Points.", "")), "Today at 14:05: Walk app! Points.");
        assert_eq!(
            found_line(&found("Maps", "body", "first\n\nsecond")),
            "Today at 14:05: Maps. first second"
        );
        let long = found_line(&found("Long", &"é".repeat(300), ""));
        assert_eq!(long, format!("Today at 14:05: Long. {}", "é".repeat(FOUND_TEXT_MAX)));
    }

    fn chat(state: pb::SessionState, pending_approvals: u32) -> pb::Chat {
        pb::Chat {
            state: state as i32,
            pending_approvals,
            ..Default::default()
        }
    }

    #[test]
    fn e1101_what_a_workspace_does_is_as_in_version_1() {
        let space = |state: WorkspaceState, step: WorkspaceStep| pb::Workspace {
            state: state as i32,
            step: step as i32,
            ..Default::default()
        };
        let ready = space(WorkspaceState::Ready, WorkspaceStep::Unspecified);
        assert_eq!(doing(&space(WorkspaceState::Moving, WorkspaceStep::MoveOut), &[]), "moving");
        assert_eq!(doing(&space(WorkspaceState::Moved, WorkspaceStep::Unspecified), &[]), "moved");
        assert_eq!(
            doing(&space(WorkspaceState::Creating, WorkspaceStep::Copy), &[]),
            "being set up (copying files)"
        );
        let mut failed = space(WorkspaceState::Failed, WorkspaceStep::Setup);
        assert_eq!(doing(&failed, &[]), "its setup failed");
        failed.error = Some(pb::Error {
            code: 0,
            message: "npm install failed".into(),
        });
        assert_eq!(doing(&failed, &[]), "its setup failed: npm install failed");
        assert_eq!(doing(&ready, &[]), "no chat yet");
        use pb::SessionState as S;
        let chats = [
            chat(S::Idle, 0),
            chat(S::Running, 0),
            chat(S::Idle, 1),
            chat(S::Starting, 0),
            chat(S::Idle, 0),
            chat(S::Idle, 0),
        ];
        let refs: Vec<&pb::Chat> = chats.iter().collect();
        assert_eq!(doing(&ready, &refs), "1 chat waiting for the owner, 2 chats working, 3 chats done");
    }

    // ------------------------------------------------------------ card EV1

    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};

    /// A stand-in for `claude`: a shell script.
    fn script(folder: &Path, name: &str, body: &str) -> PathBuf {
        let path = folder.join(name);
        std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).expect("write");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("mode");
        path
    }

    #[tokio::test]
    async fn ev1_web_search_runs_claude_with_the_web_tools_only_in_an_empty_folder() {
        let dir = tempfile::tempdir().expect("temp dir");
        let seen = dir.path().join("seen");
        let program = script(
            dir.path(),
            "claude",
            &format!(
                "pwd > {seen}; ls -A >> {seen}; for a in \"$@\"; do printf '%s\\n' \"$a\" >> {seen}; done; printf '  It rained in Paris on 22 November.  \\n'",
                seen = seen.display()
            ),
        );
        let folder = dir.path().join("search");
        let searched = search_web(&program, "rain in Paris", &folder, Duration::from_secs(20)).await;
        assert_eq!(searched, Searched::Answer("It rained in Paris on 22 November.".into()));
        let seen = std::fs::read_to_string(&seen).expect("the stand-in ran");
        let lines: Vec<&str> = seen.lines().collect();
        assert_eq!(
            std::fs::canonicalize(lines[0]).expect("its folder"),
            std::fs::canonicalize(&folder).expect("the folder")
        );
        // The folder was empty: the next line is the first argument.
        assert_eq!(lines[1], "-p");
        assert!(lines[2].starts_with("Search the web") && lines[2].ends_with("while he walks: rain in Paris"));
        let flags = lines[3..].join(" ");
        assert!(flags.contains("say its date"), "{flags}");
        assert!(
            flags.ends_with(
                "--model claude-haiku-5-5 --tools WebSearch --allowedTools WebSearch --max-turns 4 \
                 --output-format text --strict-mcp-config --setting-sources  --no-session-persistence"
            ),
            "{flags}"
        );
    }

    #[tokio::test]
    async fn ev1_web_search_is_killed_at_its_time_and_says_why_it_failed() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = dir.path().join("search");
        // The time limit: the stand-in and the sleep that it started are killed.
        let pid = dir.path().join("pid");
        let slow = script(
            dir.path(),
            "slow",
            &format!("sleep 30 & echo $! > {pid}.new && mv {pid}.new {pid}; wait", pid = pid.display()),
        );
        let started = std::time::Instant::now();
        let into = folder.clone();
        let run = tokio::spawn(async move { search_web(&slow, "q", &into, Duration::from_secs(3)).await });
        let started_sleep = async {
            while !pid.exists() {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        };
        tokio::time::timeout(Duration::from_secs(5), started_sleep)
            .await
            .expect("the stand-in runs");
        assert_eq!(run.await.expect("the search"), Searched::TimedOut);
        assert!(started.elapsed() < Duration::from_secs(10));
        gone(pid_in(&pid), "the sleep that it started").await;
        // A failure: its cause for the log, never the answer.
        let failing = script(dir.path(), "failing", "echo 'half an answer'; echo 'Error: no login' >&2; exit 1");
        let Searched::Failed(cause) = search_web(&failing, "q", &folder, Duration::from_secs(20)).await else {
            panic!("a failure")
        };
        assert!(cause.ends_with(": Error: no login") && !cause.contains("half"), "{cause}");
        let max_turns = script(dir.path(), "turns", "echo 'Error: Reached max turns (4)'; exit 1");
        let Searched::Failed(cause) = search_web(&max_turns, "q", &folder, Duration::from_secs(20)).await else {
            panic!("a failure")
        };
        assert!(cause.ends_with(": Error: Reached max turns (4)"), "{cause}");
        let missing = search_web(&dir.path().join("no-claude"), "q", &folder, Duration::from_secs(20)).await;
        assert!(matches!(missing, Searched::Failed(cause) if cause.starts_with("claude did not start")));
        // Nothing said, and an answer that is too long.
        let quiet = script(dir.path(), "quiet", "printf '\\n'");
        assert_eq!(search_web(&quiet, "q", &folder, Duration::from_secs(20)).await, Searched::Nothing);
        let long = script(dir.path(), "long", "i=0; while [ $i -lt 1500 ]; do printf 'é'; i=$((i+1)); done");
        let Searched::Answer(answer) = search_web(&long, "q", &folder, Duration::from_secs(20)).await else {
            panic!("an answer")
        };
        assert_eq!(answer, "é".repeat(VOICE_WEB_SEARCH_ANSWER_MAX_BYTES / 2));
    }

    /// True while the process `pid` is there.
    fn alive(pid: i32) -> bool {
        rustix::process::Pid::from_raw(pid).is_some_and(|pid| rustix::process::test_kill_process(pid).is_ok())
    }

    async fn gone(pid: i32, what: &str) {
        let wait = async {
            while alive(pid) {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        };
        tokio::time::timeout(Duration::from_secs(5), wait)
            .await
            .unwrap_or_else(|_| panic!("{what} is killed"));
    }

    fn pid_in(file: &Path) -> i32 {
        std::fs::read_to_string(file).expect("pid").trim().parse().expect("a pid")
    }

    #[tokio::test]
    async fn ev1_a_search_that_ended_does_not_wait_for_what_holds_its_pipes() {
        let dir = tempfile::tempdir().expect("temp dir");
        let pid = dir.path().join("pid");
        // The answer, then a process left behind that holds stdout and stderr open.
        let program = script(
            dir.path(),
            "claude",
            &format!("echo 'Sunny.'; sleep 30 & echo $! > {}; exit 0", pid.display()),
        );
        let started = std::time::Instant::now();
        let searched = search_web(&program, "q", &dir.path().join("search"), Duration::from_secs(20)).await;
        assert_eq!(searched, Searched::Answer("Sunny.".into()));
        assert!(started.elapsed() < Duration::from_secs(5), "{:?}", started.elapsed());
        gone(pid_in(&pid), "what it left behind").await;
    }

    #[tokio::test]
    async fn ev1_a_search_stopped_with_its_talk_kills_its_whole_group() {
        let dir = tempfile::tempdir().expect("temp dir");
        let (leader, child) = (dir.path().join("leader"), dir.path().join("child"));
        let program = script(
            dir.path(),
            "claude",
            &format!("echo $$ > {}; sleep 30 & echo $! > {}; wait", leader.display(), child.display()),
        );
        let folder = dir.path().join("search");
        let run = tokio::spawn(async move { search_web(&program, "q", &folder, Duration::from_secs(30)).await });
        let wait = async {
            while !(leader.exists() && child.exists() && std::fs::read_to_string(&child).is_ok_and(|text| text.ends_with('\n'))) {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        };
        tokio::time::timeout(Duration::from_secs(5), wait).await.expect("the search runs");
        run.abort();
        assert!(run.await.expect_err("aborted").is_cancelled());
        gone(pid_in(&leader), "the stand-in").await;
        gone(pid_in(&child), "what it started").await;
    }

    /// An engine of a temp root with no network, as `push.rs` makes one, with
    /// `git` for the to-do file.
    async fn test_engine() -> (tempfile::TempDir, Engine) {
        let dir = tempfile::Builder::new().prefix("pwev1").tempdir_in("/tmp").expect("temp dir");
        let paths = bastion_core::Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(dir.path().join("root/state")).expect("state");
        let store: bastion_store::SharedStore = Arc::new(Mutex::new(bastion_store::Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = bastion_term::registry::RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = bastion_term::registry::Registry::load(options).await.expect("the registry");
        let engine = Engine::start(crate::engine::EngineOptions {
            paths,
            store,
            registry,
            tools: Ok(crate::tools::Tools {
                git: git_program(),
                gh: PathBuf::from("/no/such/gh"),
            }),
            home: dir.path().join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (dir, engine)
    }

    fn arguments(json: Value) -> Map<String, Value> {
        match json {
            Value::Object(map) => map,
            _ => panic!("an object"),
        }
    }

    #[tokio::test]
    async fn ev1_web_search_of_the_engine_runs_the_named_claude_and_leaves_no_folder() {
        let (dir, engine) = test_engine().await;
        let none = engine
            .talk_tool_apart("web_search", &arguments(serde_json::json!({"query": " "})), "talk-1", None)
            .await;
        assert!(none.is_error && none.text == "Say what to search for.");
        let program = script(dir.path(), "claude", "echo 'Meta bought it on 3 November.'");
        let settings = serde_json::json!({"claude_path": program.to_string_lossy()});
        std::fs::write(engine.paths().settings_file(), settings.to_string()).expect("settings");
        let answer = engine
            .talk_tool_apart("web_search", &arguments(serde_json::json!({"query": "Conductor"})), "talk-1", None)
            .await;
        assert!(
            !answer.is_error && answer.text == "Meta bought it on 3 November.",
            "{}",
            answer.text
        );
        let left: Vec<_> = std::fs::read_dir(engine.paths().tmp()).expect("state/tmp").collect();
        assert!(left.is_empty(), "{left:?}");
        let gone = serde_json::json!({"claude_path": dir.path().join("no-claude").to_string_lossy()});
        std::fs::write(engine.paths().settings_file(), gone.to_string()).expect("settings");
        let failed = engine
            .talk_tool_apart("web_search", &arguments(serde_json::json!({"query": "Conductor"})), "talk-1", None)
            .await;
        assert!(failed.is_error && failed.text == SEARCH_FAILED, "{}", failed.text);
    }

    #[tokio::test]
    async fn ev1_save_feedback_stores_a_row_of_the_talk_and_refuses_another_kind() {
        let (_dir, engine) = test_engine().await;
        let said = |kind: &str| arguments(serde_json::json!({"kind": kind, "title": " Too slow to answer ", "details": "It waited."}));
        let saved = engine.talk_tool("save_feedback", &said("bad_design"), "talk-1", "phone-1");
        assert!(!saved.is_error && saved.text == "Feedback saved.", "{}", saved.text);
        let rows = engine.list_feedback().expect("the feedback").feedback;
        assert_eq!(rows.len(), 1);
        let row = &rows[0];
        assert_eq!(
            (row.kind(), row.state(), row.title.as_str(), row.details.as_str()),
            (
                pb::FeedbackKind::BadDesign,
                pb::FeedbackState::New,
                "Too slow to answer",
                "It waited."
            )
        );
        assert_eq!(
            (row.chat_id.as_str(), row.workspace_id.as_str(), row.project_id.as_str()),
            ("talk-1", "", "")
        );
        assert_eq!((row.agent.as_str(), row.model.as_str()), ("voice", "elevenlabs"));
        let praise = engine.talk_tool("save_feedback", &said("praise"), "talk-1", "phone-1");
        assert!(
            praise.is_error && praise.text == "kind must be missing_tool, bad_design or error.",
            "{}",
            praise.text
        );
        let untitled = arguments(serde_json::json!({"kind": "error", "title": "  ", "details": ""}));
        assert!(engine.talk_tool("save_feedback", &untitled, "talk-1", "phone-1").is_error);
        assert_eq!(engine.list_feedback().expect("the feedback").feedback.len(), 1);
        // FEEDBACK_PER_HOUR for one talk.
        for _ in 1..bastion_core::limits::FEEDBACK_PER_HOUR {
            assert!(!engine.talk_tool("save_feedback", &said("error"), "talk-1", "phone-1").is_error);
        }
        let more = engine.talk_tool("save_feedback", &said("error"), "talk-1", "phone-1");
        assert!(more.is_error && more.text == "Too much feedback from this talk. Try again in an hour.");
        assert!(!engine.talk_tool("save_feedback", &said("error"), "talk-2", "phone-1").is_error);
    }

    fn git_program() -> PathBuf {
        ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed")
    }

    fn git(folder: &Path, args: &[&str]) {
        let output = std::process::Command::new(git_program())
            .args(args)
            .current_dir(folder)
            .envs([
                ("GIT_CONFIG_GLOBAL", "/dev/null"),
                ("GIT_CONFIG_NOSYSTEM", "1"),
                ("GIT_AUTHOR_NAME", "Test"),
                ("GIT_AUTHOR_EMAIL", "test@example.com"),
                ("GIT_COMMITTER_NAME", "Test"),
                ("GIT_COMMITTER_EMAIL", "test@example.com"),
            ])
            .output()
            .expect("git runs");
        assert!(output.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&output.stderr));
    }

    /// A commit of `docs/TODO.md` with `text` on `develop` of `work`, pushed.
    fn push_todo(work: &Path, text: &str) {
        std::fs::create_dir_all(work.join("docs")).expect("docs");
        std::fs::write(work.join("docs/TODO.md"), text).expect("write");
        git(work, &["add", "docs/TODO.md"]);
        git(work, &["commit", "-q", "-m", "todo"]);
        git(work, &["push", "-q", "origin", "develop"]);
    }

    fn add_project(engine: &Engine, name: &str, main: &Path, origin: &Path) {
        let organization_id = new_id();
        engine
            .store(|s| {
                s.insert_organization(&pb::Organization {
                    organization_id: organization_id.clone(),
                    name: format!("Org of {name}"),
                    ..Default::default()
                })?;
                s.insert_project(&bastion_store::ProjectRow {
                    project_id: new_id(),
                    name: name.into(),
                    organization_id: organization_id.clone(),
                    kind: pb::ProjectKind::Git,
                    origin_url: origin.to_string_lossy().into_owned(),
                    main_path: main.to_string_lossy().into_owned(),
                    settings: pb::ProjectSettings {
                        base_branch: "develop".into(),
                        ..Default::default()
                    },
                    branch_prefix: String::new(),
                    created_ms: 1,
                })
            })
            .expect("a project");
    }

    #[tokio::test]
    async fn ev1_the_todo_file_is_fetched_from_github_kept_a_minute_and_its_project_named() {
        let (dir, engine) = test_engine().await;
        let top = dir.path();
        let (origin, work, main) = (top.join("origin.git"), top.join("work"), top.join("main"));
        std::fs::create_dir_all(&origin).expect("origin");
        git(&origin, &["init", "-q", "--bare", "-b", "develop"]);
        git(top, &["clone", "-q", origin.to_str().expect("path"), "work"]);
        git(&work, &["checkout", "-q", "-b", "develop"]);
        push_todo(&work, "# To do\n\n## 1. First\n\nOld text.\n");
        git(top, &["clone", "-q", origin.to_str().expect("path"), "main"]);
        // GitHub moves on after the clone: the tool fetches it.
        push_todo(
            &work,
            "# To do\n\n## 1. First\n\nWalk text.\n\n## 2. Voice agent\n\nWeb search by voice.\n",
        );
        add_project(&engine, "Bastion", &main, &origin);
        let call = |name: &'static str, json: Value| {
            let engine = engine.clone();
            async move { engine.talk_tool_apart(name, &arguments(json), "talk-1", None).await }
        };

        let listed = call("list_todos", serde_json::json!({})).await;
        assert_eq!((listed.is_error, listed.text.as_str()), (false, "1: First\n2: Voice agent"));
        // Within VOICE_TODO_CACHE the text read is used again.
        push_todo(&work, "# To do\n\n## 1. First\n\nNewer text.\n");
        let read = call("read_todo", serde_json::json!({"project": "BASTION", "section": 1})).await;
        assert_eq!((read.is_error, read.text.as_str()), (false, "## 1. First\n\nWalk text."));
        let unknown = call("read_todo", serde_json::json!({"project": "Harbor", "section": "1"})).await;
        assert_eq!(
            (unknown.is_error, unknown.text.as_str()),
            (true, "No project is named Harbor. The projects are: Bastion.")
        );

        // A second project with no to-do file: a name is needed only when two have one.
        let (bare, other) = (top.join("bare.git"), top.join("other"));
        std::fs::create_dir_all(&bare).expect("bare");
        git(&bare, &["init", "-q", "--bare", "-b", "develop"]);
        git(top, &["clone", "-q", bare.to_str().expect("path"), "other"]);
        git(&other, &["checkout", "-q", "-b", "develop"]);
        std::fs::write(other.join("README"), "x").expect("write");
        git(&other, &["add", "README"]);
        git(&other, &["commit", "-q", "-m", "readme"]);
        git(&other, &["push", "-q", "origin", "develop"]);
        add_project(&engine, "FitFight", &other, &bare);
        let still = call("read_todo", serde_json::json!({"section": "2"})).await;
        assert_eq!(
            (still.is_error, still.text.as_str()),
            (false, "## 2. Voice agent\n\nWeb search by voice.")
        );
        let none = call("list_todos", serde_json::json!({"project": "fit fight"})).await;
        assert_eq!(
            (none.is_error, none.text.as_str()),
            (true, "The project FitFight has no docs/TODO.md on origin/develop.")
        );
        let bad = call("read_todo", serde_json::json!({"section": true})).await;
        assert_eq!(
            (bad.is_error, bad.text.as_str()),
            (true, "The argument section is missing or is not a text.")
        );
        assert!(std::fs::read_dir(engine.paths().tmp()).expect("state/tmp").next().is_none());
    }

    #[test]
    fn e1101_a_tool_argument_must_be_a_text() {
        let arguments: Map<String, Value> = serde_json::from_str(r#"{"query": 3}"#).expect("JSON");
        assert_eq!(
            text(&arguments, "query"),
            Err("The argument query is missing or is not a text.".to_string())
        );
        assert!(text(&arguments, "title").is_err());
    }

    // ------------------------------------------------------------ card EV2

    #[tokio::test]
    async fn ev2_web_search_runs_the_model_by_its_full_id() {
        let dir = tempfile::tempdir().expect("temp dir");
        let seen = dir.path().join("seen");
        let program = script(
            dir.path(),
            "claude",
            &format!("for a in \"$@\"; do printf '%s\\n' \"$a\" >> {}; done; echo ok", seen.display()),
        );
        let searched = search_web(&program, "q", &dir.path().join("search"), Duration::from_secs(20)).await;
        assert_eq!(searched, Searched::Answer("ok".into()));
        let seen = std::fs::read_to_string(&seen).expect("the arguments");
        let args: Vec<&str> = seen.lines().collect();
        let at = args.iter().position(|arg| *arg == "--model").expect("--model");
        assert_eq!(args[at + 1], "claude-haiku-5-5");
        assert_eq!(args.iter().filter(|arg| **arg == "--model").count(), 1);
    }

    /// A git project `name` whose origin has `todo` as `docs/TODO.md` on
    /// `develop`, and its clone.
    fn todo_project(engine: &Engine, top: &Path, name: &str, todo: &str) {
        let (origin, work) = (top.join(format!("{name}.git")), top.join(format!("{name}-work")));
        std::fs::create_dir_all(&origin).expect("origin");
        git(&origin, &["init", "-q", "--bare", "-b", "develop"]);
        let origin_text = origin.to_str().expect("path");
        git(top, &["clone", "-q", origin_text, &format!("{name}-work")]);
        git(&work, &["checkout", "-q", "-b", "develop"]);
        push_todo(&work, todo);
        git(top, &["clone", "-q", origin_text, name]);
        add_project(engine, name, &top.join(name), &origin);
    }

    /// True when a file under `folder` holds `text`.
    fn holds(folder: &Path, text: &str) -> bool {
        let mut folders = vec![folder.to_path_buf()];
        while let Some(here) = folders.pop() {
            let Ok(entries) = std::fs::read_dir(&here) else { continue };
            for entry in entries.flatten() {
                let path = entry.path();
                if path.is_dir() {
                    folders.push(path);
                } else if std::fs::read(&path).is_ok_and(|bytes| bytes.windows(text.len()).any(|window| window == text.as_bytes())) {
                    return true;
                }
            }
        }
        false
    }

    /// The workspace that `answer` names, once its chat has a first
    /// message: the workspace and the chat.
    async fn started(engine: &Engine, answer: &ToolAnswer) -> (pb::Workspace, bastion_store::ChatRow) {
        assert!(!answer.is_error, "{}", answer.text);
        let name = answer
            .text
            .strip_prefix("Started: ")
            .and_then(|rest| rest.strip_suffix(" is writing it. The PR will show on your Mac."))
            .unwrap_or_else(|| panic!("{}", answer.text))
            .to_string();
        let find = || -> Option<(pb::Workspace, bastion_store::ChatRow)> {
            let projects = engine.store(|s| s.projects()).ok()?;
            let spaces = engine.store(|s| s.workspaces_of(&projects[0].project_id)).ok()?;
            let space = spaces.into_iter().find(|space| space.name == name)?;
            let chats = engine.store(|s| s.chats_of(&space.workspace_id)).ok()?;
            let chat = chats.into_iter().find(|chat| !chat.title.is_empty())?;
            Some((space, chat))
        };
        let wait = async {
            loop {
                if let Some(found) = find() {
                    return found;
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        };
        tokio::time::timeout(Duration::from_secs(60), wait)
            .await
            .expect("the workspace and its chat")
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn ev2_add_and_change_start_a_workspace_and_a_chat_with_the_words() {
        let (dir, engine) = test_engine().await;
        let top = dir.path();
        // The agent of the chats: a stand-in that fails at once, never the claude of this Mac.
        let program = script(top, "claude", "exit 1");
        let settings = serde_json::json!({"claude_path": program.to_string_lossy()});
        std::fs::write(engine.paths().settings_file(), settings.to_string()).expect("settings");
        todo_project(
            &engine,
            top,
            "Bastion",
            "# To do\n\n## 1. First\n\nText.\n\n## 2. Voice agent\n\n### 2.1 Search\n\nWeb.\n",
        );
        let call = |name: &'static str, json: Value| {
            let engine = engine.clone();
            async move {
                engine
                    .talk_tool_apart(name, &arguments(json), "talk-ev2", Some("Yes, go ahead."))
                    .await
            }
        };

        let words = "A mode for walks: ev2-walk-words, with `ticks` and \"quotes\".";
        let added = call("add_todo", serde_json::json!({"title": "Walk mode", "what": words})).await;
        let (space, chat) = started(&engine, &added).await;
        // A workspace of its own on the base branch, and a chat of the default agent.
        assert_eq!((space.start_ref.as_str(), chat.agent.as_str()), ("origin/develop", "claude"));
        assert_eq!(chat.title, "Voice to-do: add \u{2014} Walk mode");
        let folder = engine.paths().chat(&chat.chat_id);
        assert!(holds(&folder, "ev2-walk-words"), "the first message holds his words");
        assert!(holds(&folder, "Yes, go ahead."), "and his reply");

        // A part given as a number, and the change in his words.
        let changed = call(
            "change_todo",
            serde_json::json!({"section": 2.1, "change": "Say ev2-change-words."}),
        )
        .await;
        let (other, chat) = started(&engine, &changed).await;
        assert_ne!(other.workspace_id, space.workspace_id);
        assert_eq!(chat.title, "Voice to-do: change \u{2014} section 2.1");
        assert!(holds(&engine.paths().chat(&chat.chat_id), "ev2-change-words"));

        // With no yes just before it, nothing starts.
        for reply in [None, Some("No."), Some("Add walk mode to my list and the music thing too.")] {
            let words = serde_json::json!({"title": "Walk mode", "what": "x"});
            let refused = engine.talk_tool_apart("add_todo", &arguments(words), "talk-ev2", reply).await;
            assert_eq!((refused.is_error, refused.text.as_str()), (true, NEED_YES), "{reply:?}");
        }
        let change = serde_json::json!({"section": "1", "change": "x"});
        let unchanged = engine.talk_tool_apart("change_todo", &arguments(change), "talk-ev2", None).await;
        assert_eq!((unchanged.is_error, unchanged.text.as_str()), (true, NEED_YES));

        // Errors in plain words, and no workspace for them.
        let answers = [
            (
                call("change_todo", serde_json::json!({"section": "9", "change": "x"})).await,
                "The to-do file has no section 9. The last one is 2.",
            ),
            (
                call("add_todo", serde_json::json!({"project": "Harbor", "title": "t", "what": "w"})).await,
                "No project is named Harbor. The projects are: Bastion.",
            ),
            (
                call("add_todo", serde_json::json!({"title": " ", "what": "w"})).await,
                "Say the title of the to-do and what it is.",
            ),
            (
                call("change_todo", serde_json::json!({"section": "1"})).await,
                "The argument change is missing or is not a text.",
            ),
        ];
        for (answer, said) in answers {
            assert_eq!((answer.is_error, answer.text.as_str()), (true, said));
        }
        let projects = engine.store(|s| s.projects()).expect("projects");
        assert_eq!(
            engine
                .store(|s| s.workspaces_of(&projects[0].project_id))
                .expect("workspaces")
                .len(),
            2
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn ev2_a_change_that_fails_after_its_answer_is_on_the_feedback_page() {
        use bastion_protocol::pb::host_event::Event;
        let (_dir, engine) = test_engine().await;
        let pending = |subject: &str| talk_todo_pr::Pending {
            workspace_id: "ws-1".into(),
            project_id: "project-1".into(),
            talk_id: "talk-9".into(),
            subject: subject.into(),
            prompt: "Voice to-do: add".into(),
        };
        let workspace = |state: WorkspaceState, error: &str| pb::Workspace {
            workspace_id: "ws-1".into(),
            name: "lima".into(),
            state: state as i32,
            error: (!error.is_empty()).then(|| pb::Error {
                code: 0,
                message: error.into(),
            }),
            ..Default::default()
        };
        // The workspace gets its name (the tool says "Started"), then fails.
        let (events, seen) = tokio::sync::broadcast::channel(16);
        let (named, name) = tokio::sync::oneshot::channel();
        let task = tokio::spawn(engine.clone().chat_when_ready(pending("Walk mode"), seen, named));
        let other = pb::Workspace {
            workspace_id: "ws-other".into(),
            ..Default::default()
        };
        events.send((1, Event::WorkspaceUpserted(other))).expect("sent");
        events
            .send((2, Event::WorkspaceUpserted(workspace(WorkspaceState::Creating, ""))))
            .expect("sent");
        assert_eq!(name.await.expect("a name"), Ok("lima".to_string()));
        let failed = workspace(WorkspaceState::Failed, "git worktree add failed");
        events.send((3, Event::WorkspaceUpserted(failed))).expect("sent");
        task.await.expect("the task");
        // Ready, but its chat cannot start: the store has no such workspace.
        let (events, seen) = tokio::sync::broadcast::channel(16);
        let (named, _name) = tokio::sync::oneshot::channel();
        let task = tokio::spawn(engine.clone().chat_when_ready(pending("section 2.1"), seen, named));
        events
            .send((1, Event::WorkspaceUpserted(workspace(WorkspaceState::Ready, ""))))
            .expect("sent");
        task.await.expect("the task");

        let mut rows = engine.list_feedback().expect("the feedback").feedback;
        rows.sort_by_key(|row| row.title.clone());
        let seen: Vec<(pb::FeedbackKind, &str, &str, &str, &str, &str)> = rows
            .iter()
            .map(|row| {
                (
                    row.kind(),
                    row.title.as_str(),
                    row.chat_id.as_str(),
                    row.agent.as_str(),
                    row.workspace_id.as_str(),
                    row.project_id.as_str(),
                )
            })
            .collect();
        let row = |title| (pb::FeedbackKind::Error, title, "talk-9", "voice", "ws-1", "project-1");
        assert_eq!(
            seen,
            [row("To-do PR not started: Walk mode"), row("To-do PR not started: section 2.1")]
        );
        assert_eq!(rows[0].details, "its workspace lima failed to set up: git worktree add failed");
        assert!(rows[1].details.starts_with("its chat did not start: "), "{}", rows[1].details);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_search_web_rotates_claude_account_on_usage_limit() {
        let (dir, engine) = test_engine().await;
        let dir_b = dir.path().join("home/.claude-b");
        std::fs::create_dir_all(&dir_b).expect("claude-b");
        let fake = script(
            dir.path(),
            "claude-search",
            &format!(
                "if [ \"$CLAUDE_CONFIG_DIR\" = \"{}\" ]; then echo 'Fresh account answer.'; exit 0; else echo \"You've hit your 5-hour limit\"; exit 1; fi",
                dir_b.display()
            ),
        );
        std::fs::write(
            engine.paths().settings_file(),
            serde_json::json!({"claude_path": fake.to_string_lossy()}).to_string(),
        )
        .expect("settings");
        engine
            .store(|s| {
                let mut org = s.first_organization()?;
                org.accounts = vec![
                    pb::AgentAccount {
                        account_id: "1".into(),
                        agent: "claude".into(),
                        name: "a".into(),
                    },
                    pb::AgentAccount {
                        account_id: "2".into(),
                        agent: "claude".into(),
                        name: "b".into(),
                    },
                ];
                s.update_organization(&org)
            })
            .expect("accounts");

        let answer = engine.web_search(&arguments(serde_json::json!({"query": "weather"}))).await;
        assert!(!answer.is_error, "{}", answer.text);
        assert_eq!(answer.text, "Fresh account answer.");
        assert_eq!(engine.host_accounts(AgentKind::Claude), ["b", "a"]);
    }
}
