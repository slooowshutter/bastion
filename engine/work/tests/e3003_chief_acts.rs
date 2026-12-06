//! Acceptance tests of card E3003: Chief's tools that act, the level of a
//! workspace, the hold and the draft, the owner's decision, and the four
//! tools that always ask (CONTRACTS-30.md section 3 and 5.2).
//!
//! A whole engine, the real `git`, a script in the place of `gh`, and the
//! stand-in `claude` of the acceptance tests: no test calls a model, and
//! none talks to GitHub. The agent of a thread is the test itself: it sends
//! `tools/call` messages to the hub of the thread, as `bastion mcp` does.
//! The clock of the hold is held by the test (`Engine::set_chief_clock`),
//! so no test waits the five seconds.
//!
//! Chief's project is put into the store as `open_chief` makes it (a plain
//! folder with `chief` set): card E3001 builds that command.

mod common;

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use bastion_core::limits::{CHIEF_DRAFTS_MAX, CHIEF_STEER_SENDS_MAX, CHIEF_TEXT_MAX_BYTES, CHIEF_UNDO_WAIT};
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::prompt_block::Block;
use bastion_protocol::pb::{
    ChiefActionKind as Kind, ChiefActionState as State, ChiefDecisionKind as Decision, ErrorCode, WorkspaceLevel as Level,
};
use bastion_store::{GitLoginRow, ProjectRow};
use bastion_term::registry::{Caller, Upper};
use common::claude_world::{ClaudeWorld, STAND_IN};
use common::codex_world::CodexWorld;
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, write};
use serde_json::{Value, json};

/// 5.2: the first line of the text that an agent gets from Chief.
const FROM_CHIEF: &str = "From Chief, the owner's main agent, for the owner:";

/// 5.2: the first line of a prompt of the engine, a wake of a thread.
const FROM_BASTION: &str = "From Bastion, not from the owner:";

/// The script in the place of `gh`. Each run adds one line to `gh/calls`.
/// `gh/<a>-<b>.status` makes `gh a b` fail with that status and print
/// `gh/<a>-<b>.stderr`. Else `pr list`, `pr view`, `pr create` and `repo
/// view` print their file, and `pr merge` prints nothing.
const GH: &str = r#"dir="$(dirname "$0")/gh"
{ for a in "$@"; do printf '[%s]' "$a"; done; printf '\n'; } >> "$dir/calls"
what="$1-$2"
if [ -e "$dir/$what.status" ]; then
  [ -e "$dir/$what.stderr" ] && cat "$dir/$what.stderr" >&2
  exit "$(cat "$dir/$what.status")"
fi
case "$what" in
  pr-list) cat "$dir/list.json" ;;
  pr-view) cat "$dir/view.json" ;;
  pr-create) cat "$dir/create.out" ;;
  repo-view) cat "$dir/repo.json" ;;
  pr-merge) ;;
  *) echo "unexpected: gh $*" >&2; exit 9 ;;
esac"#;

/// The commit of the head of the pull request of the script.
const HEAD: &str = "0123456789abcdef0123456789abcdef01234567";

/// Where the clock of the hold starts in a test.
const T0: u64 = 1_900_000_000_000;

const HOLD: u64 = CHIEF_UNDO_WAIT.as_millis() as u64;

struct World {
    c: ClaudeWorld,
    gh: PathBuf,
    /// Chief's own workspace.
    home: pb::Workspace,
    /// The thread that the test speaks for.
    thread: String,
    now: AtomicU64,
    /// The actions that `made` gave already.
    seen: Mutex<HashSet<String>>,
}

/// The text of a tool result, and its `isError`.
fn result(reply: &Value) -> (String, bool) {
    let result = &reply["result"];
    assert!(result.is_object(), "not a tool result: {reply}");
    (
        result["content"][0]["text"].as_str().unwrap_or_default().to_string(),
        result["isError"].as_bool().unwrap_or(false),
    )
}

async fn until(what: &str, done: impl Fn() -> bool) {
    let deadline = Instant::now() + PATIENCE;
    while !done() {
        assert!(Instant::now() < deadline, "never: {what}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

fn commit_in(folder: &Path, name: &str) {
    write(&folder.join(name), name);
    git(folder, &["add", name]);
    git(folder, &["commit", "-q", "-m", name]);
}

impl World {
    /// An engine with the git project `demo` and one workspace of it,
    /// Chief's project, and one thread. The clock of the hold stands at `T0`.
    ///
    /// The thread is a chat of the replay `codex`, which never takes the
    /// gate of the stand-in `claude`: a wake that the engine sends to the
    /// thread (section 6) cannot take the place of a chat that a test holds
    /// in its turn.
    async fn new() -> World {
        let world = World::bare().await;
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: world.home.workspace_id.clone(),
            agent: "codex".to_string(),
            ..Default::default()
        });
        let thread = match world.run(create).await {
            Ok(Outcome::Chat(chat)) => chat.chat_id,
            other => panic!("create_chat: {other:?}"),
        };
        World { thread, ..world }
    }

    /// As `new`, with a thread of the stand-in `claude`, which `open_turn`
    /// holds in a turn: for the tools that ask.
    async fn asking() -> World {
        let world = World::bare().await;
        let thread = world.c.claude_chat_in(&world.home.workspace_id).await.chat_id;
        World { thread, ..world }
    }

    /// As `new`, with no thread yet.
    async fn bare() -> World {
        let w = EngineWorld::new(GH).await;
        let gh = w.top.join("gh");
        std::fs::create_dir_all(&gh).expect("folder");
        write(&gh.join("list.json"), "[]");
        write(&gh.join("view.json"), r#"{"statusCheckRollup":[]}"#);
        write(&gh.join("create.out"), "");
        write(&gh.join("repo.json"), "{}");
        write(&gh.join("calls"), "");
        // As `ClaudeWorld::new`, on an engine with this script for `gh`.
        let c = CodexWorld::new_on(w, "text", &["--hub-ready", "--only-hub"]).await;
        let claude = c.bin.join("claude");
        write(&claude, &STAND_IN.replace("BIN_FOLDER", &c.bin.to_string_lossy()));
        std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex") }, "claude_path": claude }).to_string(),
        );
        tokio::task::spawn_blocking(move || {
            let warm = std::process::Command::new(&claude).arg("--warm").status();
            assert!(warm.is_ok_and(|status| status.success()), "the claude stand-in runs");
        })
        .await
        .expect("the warm-up");
        let c = ClaudeWorld { c };
        let home = chief_project(&c.c.w);
        c.c.w.engine.set_chief_clock(Some(T0));
        World {
            c,
            gh,
            home,
            thread: String::new(),
            now: AtomicU64::new(T0),
            seen: Mutex::new(HashSet::new()),
        }
    }

    fn w(&self) -> &EngineWorld {
        &self.c.c.w
    }

    /// The first workspace of `demo`.
    fn first(&self) -> pb::Workspace {
        self.w().stored_workspace(&self.c.c.workspace.workspace_id)
    }

    /// The time of the clock of the hold.
    fn now(&self) -> u64 {
        self.now.load(Ordering::SeqCst)
    }

    /// Moves the clock of the hold forward.
    fn forward(&self, ms: u64) {
        let now = self.now.fetch_add(ms, Ordering::SeqCst) + ms;
        self.w().engine.set_chief_clock(Some(now));
    }

    /// One message of the agent of `chat_id` to its hub, and the reply.
    async fn hub(&self, chat_id: &str, message: Value) -> Option<Value> {
        static NEXT: AtomicU64 = AtomicU64::new(5_000_000);
        let caller = Caller {
            device_id: CLI_DEVICE_ID.to_string(),
            local: true,
            connection: NEXT.fetch_add(1, Ordering::Relaxed),
            peer_pid: None,
        };
        let command = pb::Command {
            command_id: new_id(),
            body: Some(Body::HubCall(pb::HubCall {
                chat_id: chat_id.to_string(),
                message: message.to_string(),
            })),
        };
        match self.w().engine.execute_from(command, &caller).await.result.expect("a result") {
            Outcome::HubReply(reply) if reply.reply.is_empty() => None,
            Outcome::HubReply(reply) => Some(serde_json::from_str(&reply.reply).expect("a JSON reply")),
            other => panic!("hub_call: {other:?}"),
        }
    }

    /// A call of a tool by the thread: the text of its result, and `isError`.
    async fn tool(&self, name: &str, arguments: Value) -> (String, bool) {
        let call = json!({"jsonrpc": "2.0", "id": new_id(), "method": "tools/call", "params": {"name": name, "arguments": arguments}});
        let reply = tokio::time::timeout(PATIENCE, self.hub(&self.thread, call))
            .await
            .unwrap_or_else(|_| panic!("the call of {name} never ended"))
            .unwrap_or_else(|| panic!("the call of {name} got no reply"));
        result(&reply)
    }

    /// A call that must answer with no error: its text.
    async fn answered(&self, name: &str, arguments: Value) -> String {
        let (text, is_error) = self.tool(name, arguments).await;
        assert!(!is_error, "{name}: {text}");
        text
    }

    /// A call that must be refused: the text of its error.
    async fn refused(&self, name: &str, arguments: Value) -> String {
        let (text, is_error) = self.tool(name, arguments).await;
        assert!(is_error, "{name} was not refused: {text}");
        text
    }

    fn stored<T>(&self, call: impl FnOnce(&bastion_store::Store) -> bastion_store::Result<T>) -> T {
        call(&self.w().store.lock().expect("lock")).expect("the store")
    }

    fn action(&self, action_id: &str) -> pb::ChiefAction {
        self.stored(|s| s.chief_action(action_id)).expect("the action")
    }

    /// The one open action that no call of `made` gave yet.
    fn made(&self) -> pb::ChiefAction {
        let mut seen = self.seen.lock().expect("lock");
        let mut new: Vec<pb::ChiefAction> = self
            .stored(|s| s.open_actions())
            .into_iter()
            .filter(|action| !seen.contains(&action.action_id))
            .collect();
        assert_eq!(new.len(), 1, "one new action: {new:?}");
        seen.insert(new[0].action_id.clone());
        new.remove(0)
    }

    /// A call that makes an action: its answer and the action.
    async fn act(&self, name: &str, arguments: Value) -> (String, pb::ChiefAction) {
        let answer = self.answered(name, arguments).await;
        (answer, self.made())
    }

    /// Waits until an action is in `state`.
    async fn ended(&self, action_id: &str, state: State) -> pb::ChiefAction {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let action = self.action(action_id);
            if action.state() == state {
                return action;
            }
            assert!(Instant::now() < deadline, "the action never got to {state:?}: {action:?}");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// A workspace as the `host` snapshot holds it.
    fn shown_workspace(&self, workspace_id: &str) -> pb::Workspace {
        let all = self.w().registry.host_snapshot().workspaces;
        all.into_iter().find(|shown| shown.workspace_id == workspace_id).expect("published")
    }

    /// The actions that the `host` snapshot holds.
    fn shown(&self) -> Vec<String> {
        let snapshot = self.w().registry.host_snapshot();
        snapshot.chief_actions.into_iter().map(|action| action.action_id).collect()
    }

    /// Runs a command as the app of the owner.
    async fn run(&self, body: Body) -> Result<Outcome, pb::Error> {
        self.w().run(body).await
    }

    /// Runs a command as the `bastion` command line.
    async fn cli(&self, body: Body) -> Result<Outcome, pb::Error> {
        let caller = Caller {
            device_id: CLI_DEVICE_ID.to_string(),
            local: true,
            connection: 77,
            peer_pid: None,
        };
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        match self.w().engine.execute_from(command, &caller).await.result.expect("a result") {
            Outcome::Error(error) => Err(error),
            outcome => Ok(outcome),
        }
    }

    /// `set_workspace_level` as the app.
    async fn level(&self, workspace_id: &str, level: Level) -> pb::Workspace {
        let set = Body::SetWorkspaceLevel(pb::SetWorkspaceLevel {
            workspace_id: workspace_id.to_string(),
            level: level as i32,
        });
        match self.run(set).await {
            Ok(Outcome::Workspace(workspace)) => workspace,
            other => panic!("set_workspace_level: {other:?}"),
        }
    }

    /// `decide_chief_action` as the app.
    async fn decide(&self, action_id: &str, decision: Decision, words: Option<&str>) -> Result<pb::ChiefAction, pb::Error> {
        let decide = Body::DecideChiefAction(pb::DecideChiefAction {
            action_id: action_id.to_string(),
            decision: decision as i32,
            text: words.map(str::to_string),
        });
        match self.run(decide).await {
            Ok(Outcome::ChiefAction(action)) => Ok(action),
            Ok(other) => panic!("decide_chief_action: {other:?}"),
            Err(error) => Err(error),
        }
    }

    /// A chat of `claude` in a workspace whose first turn, a prompt of the
    /// owner, ended: it has the title `title`.
    async fn chat(&self, workspace_id: &str, title: &str) -> pb::Chat {
        let chat = self.c.claude_chat_in(workspace_id).await;
        self.c.c.send(&chat.chat_id, title).await;
        self.c.c.turns(&chat.chat_id, 1).await;
        chat
    }

    /// Every text that an agent of a workspace got so far, of every chat.
    /// A wake of a thread is left out: its lines name the actions of the
    /// thread, with the first words of their text.
    fn got(&self) -> Vec<String> {
        self.c
            .prompts()
            .iter()
            .map(|message| message["content"][0]["text"].as_str().unwrap_or_default().to_string())
            .filter(|text| !text.starts_with(FROM_BASTION))
            .collect()
    }

    /// Waits for the text with `marker` that an agent got.
    async fn agent_got(&self, marker: &str) -> String {
        until(&format!("an agent gets {marker}"), || {
            self.got().iter().any(|text| text.contains(marker))
        })
        .await;
        self.got().into_iter().find(|text| text.contains(marker)).expect("the text")
    }

    /// The authors of the accepted prompts of a chat whose text holds `marker`.
    async fn authors(&self, chat_id: &str, marker: &str) -> Vec<String> {
        let events = self.c.c.events(chat_id).await;
        events
            .iter()
            .filter_map(|event| match &event.body {
                Some(EventBody::Prompt(prompt)) if prompt.state() == pb::PromptState::Accepted => Some(prompt),
                _ => None,
            })
            .filter(|prompt| {
                prompt
                    .blocks
                    .iter()
                    .any(|block| matches!(&block.block, Some(Block::Text(text)) if text.contains(marker)))
            })
            .map(|prompt| prompt.author.clone())
            .collect()
    }

    /// The thread is in a turn that stays open: a tool that asks can ask.
    async fn open_turn(&self) {
        self.c.gate();
        self.c.c.send(&self.thread, "Look at my workspaces.").await;
        self.c.gated().await;
    }

    /// Waits for a question of the engine in the thread that has no answer
    /// yet, and is none of `known`.
    async fn question(&self, known: &[&str]) -> pb::ApprovalRequested {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let events = self.c.c.events(&self.thread).await;
            let resolved: Vec<&str> = events
                .iter()
                .filter_map(|event| match &event.body {
                    Some(EventBody::ApprovalResolved(resolved)) => Some(resolved.request_id.as_str()),
                    _ => None,
                })
                .collect();
            let open = events.iter().find_map(|event| match &event.body {
                Some(EventBody::ApprovalRequested(asked))
                    if asked.request_id.starts_with("hub-")
                        && !known.contains(&asked.request_id.as_str())
                        && !resolved.contains(&asked.request_id.as_str()) =>
                {
                    Some(asked.clone())
                }
                _ => None,
            });
            if let Some(open) = open {
                return open;
            }
            assert!(Instant::now() < deadline, "no question of the engine came");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// The questions of the engine that the thread got so far.
    async fn questions(&self) -> Vec<pb::ApprovalRequested> {
        let events = self.c.c.events(&self.thread).await;
        events
            .iter()
            .filter_map(|event| match &event.body {
                Some(EventBody::ApprovalRequested(asked)) if asked.request_id.starts_with("hub-") => Some(asked.clone()),
                _ => None,
            })
            .collect()
    }

    fn answer(&self, request_id: &str, decision: pb::ApprovalOption, message: &str) -> Body {
        Body::AnswerApproval(pb::AnswerApproval {
            chat_id: self.thread.clone(),
            request_id: request_id.to_string(),
            decision: decision as i32,
            message: message.to_string(),
            choice_id: String::new(),
        })
    }

    /// One call of a tool that asks: the question that it asked, as the
    /// thread got it, and the result of the call after the app answered
    /// `decision`.
    async fn asked(&self, name: &str, arguments: Value, decision: pb::ApprovalOption) -> (pb::ApprovalRequested, String, bool) {
        let known: Vec<String> = self.questions().await.into_iter().map(|asked| asked.request_id).collect();
        let known: Vec<&str> = known.iter().map(String::as_str).collect();
        let call = self.tool(name, arguments);
        let answer = async {
            let asked = self.question(&known).await;
            let done = self.run(self.answer(&asked.request_id, decision, "")).await;
            assert!(matches!(done, Ok(Outcome::Done(_))), "answer_approval: {done:?}");
            asked
        };
        let ((text, is_error), asked) = tokio::join!(call, answer);
        (asked, text, is_error)
    }

    /// The runs of `gh` whose line starts with `start`.
    fn gh_calls(&self, start: &str) -> Vec<String> {
        std::fs::read_to_string(self.gh.join("calls"))
            .expect("the calls")
            .lines()
            .filter(|line| line.starts_with(start))
            .map(str::to_string)
            .collect()
    }

    /// Makes `demo` a project of GitHub for the engine, with a login for
    /// its organization, as `on_github` of `e44_pulls.rs`. Git's remote
    /// stays the bare repository of the test.
    fn on_github(&self) {
        let project = &self.c.c.project;
        let store = self.w().store.lock().expect("lock");
        let mut row = store.project(&project.project_id).expect("read").expect("the project");
        row.origin_url = "git@github.com:acme/app.git".into();
        store.update_project(&row).expect("update");
        let login = GitLoginRow {
            git_login_id: new_id(),
            name: "work".into(),
            created_ms: 2_000,
        };
        store.insert_git_login(&login).expect("a login");
        let mut organization = store
            .organization(&project.organization_id)
            .expect("read")
            .expect("the organization");
        organization.git_login_id = login.git_login_id;
        store.update_organization(&organization).expect("update");
    }

    /// The open pull request 42 of `branch`, as `gh pr list` prints it.
    fn pull_request(&self, branch: &str) {
        let listed = json!([{
            "number": 42,
            "url": "https://github.com/acme/app/pull/42",
            "state": "OPEN",
            "isDraft": false,
            "isCrossRepository": false,
            "headRefName": branch,
            "updatedAt": "2026-12-01T10:00:00Z",
            "title": "Fix the login",
            "baseRefName": "main",
            "headRefOid": HEAD,
        }]);
        write(&self.gh.join("list.json"), &listed.to_string());
    }

    /// The commit of a branch of origin, or `None`.
    fn at_origin(&self, branch: &str) -> Option<String> {
        let output = std::process::Command::new("git")
            .args(["rev-parse", "--verify", "--quiet", &format!("refs/heads/{branch}")])
            .current_dir(self.w().origin("demo"))
            .envs(common::git_env())
            .output()
            .expect("git runs");
        output
            .status
            .success()
            .then(|| String::from_utf8_lossy(&output.stdout).trim().to_string())
    }

    /// An action put into the store as it is, with no task.
    fn put(&self, state: State, kind: Kind, chat: &pb::Chat, words: &str, runs_at_ms: u64) -> pb::ChiefAction {
        let workspace = self.w().stored_workspace(&chat.workspace_id);
        let action = pb::ChiefAction {
            action_id: new_id(),
            thread_id: self.thread.clone(),
            kind: kind as i32,
            state: state as i32,
            project_id: workspace.project_id.clone(),
            workspace_id: workspace.workspace_id.clone(),
            chat_id: chat.chat_id.clone(),
            project_name: "demo".into(),
            workspace_name: workspace.name.clone(),
            chat_title: chat.title.clone(),
            text: words.to_string(),
            created_ms: runs_at_ms.saturating_sub(HOLD),
            runs_at_ms: if state == State::Held { runs_at_ms } else { 0 },
            ..Default::default()
        };
        self.stored(|s| s.put_chief_action(&action));
        self.seen.lock().expect("lock").insert(action.action_id.clone());
        action
    }
}

/// Chief's project and its one workspace, as `open_chief` makes them: a
/// plain folder `<root>/chief` with `chief` set.
fn chief_project(w: &EngineWorld) -> pb::Workspace {
    let folder = w.top.join("root/chief");
    std::fs::create_dir_all(&folder).expect("Chief's folder");
    let store = w.store.lock().expect("lock");
    let project = ProjectRow {
        project_id: new_id(),
        name: "Chief".into(),
        organization_id: store.first_organization_id().expect("the organization"),
        kind: pb::ProjectKind::Folder,
        origin_url: String::new(),
        main_path: folder.to_string_lossy().into_owned(),
        settings: pb::ProjectSettings::default(),
        branch_prefix: String::new(),
        created_ms: 9_000,
        chief: true,
    };
    store.insert_project(&project).expect("Chief's project");
    let workspace = pb::Workspace {
        workspace_id: new_id(),
        project_id: project.project_id.clone(),
        name: "Chief".into(),
        state: pb::WorkspaceState::Ready as i32,
        created_ms: 9_000,
        ..Default::default()
    };
    store.insert_workspace(&workspace).expect("its workspace");
    workspace
}

// ------------------------------------------------------- who has the tools

/// 5.2: a thread has the nine tools, in the order of the contract, none
/// with the read-only hint. A chat that is not a thread has none.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_a_thread_has_the_nine_tools_that_act() {
    let w = World::new().await;
    let listed = w
        .hub(&w.thread, json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}))
        .await
        .expect("a reply");
    let tools = listed["result"]["tools"].as_array().expect("the tools").clone();
    let names: Vec<&str> = tools.iter().map(|tool| tool["name"].as_str().expect("a name")).collect();
    let mine = [
        "send",
        "start_workspace",
        "start_chat",
        "stop_chat",
        "open_pull_request",
        "push_branch",
        "merge_pull_request",
        "archive_workspace",
        "save_idea",
    ];
    let at = names.iter().position(|name| *name == "send").expect("send is offered");
    assert_eq!(names[at..at + mine.len()], mine, "{names:?}");
    assert_eq!(names[..2], ["workspace_info", "send_feedback"]);
    let required = |name: &str| {
        let tool = tools.iter().find(|tool| tool["name"] == name).expect("the tool");
        assert_ne!(tool["annotations"]["readOnlyHint"], true, "{name} changes something");
        assert!(tool["description"].as_str().is_some_and(|text| !text.is_empty()), "{name}");
        let mut required: Vec<String> = tool["inputSchema"]["required"]
            .as_array()
            .expect("required")
            .iter()
            .map(|name| name.as_str().expect("a name").to_string())
            .collect();
        required.sort();
        let mut all: Vec<String> = tool["inputSchema"]["properties"]
            .as_object()
            .expect("properties")
            .keys()
            .cloned()
            .collect();
        all.sort();
        (required, all)
    };
    let list = |names: &[&str]| names.iter().map(|name| name.to_string()).collect::<Vec<_>>();
    assert_eq!(required("send"), (list(&["chat", "text"]), list(&["chat", "text"])));
    assert_eq!(
        required("start_workspace"),
        (
            list(&["project", "prompt"]),
            list(&["agent", "effort", "model", "project", "prompt"])
        )
    );
    assert_eq!(
        required("start_chat"),
        (
            list(&["prompt", "workspace"]),
            list(&["agent", "effort", "model", "prompt", "workspace"])
        )
    );
    assert_eq!(required("stop_chat"), (list(&["chat"]), list(&["chat"])));
    assert_eq!(
        required("open_pull_request"),
        (list(&["body", "title", "workspace"]), list(&["body", "title", "workspace"]))
    );
    for name in ["push_branch", "merge_pull_request", "archive_workspace"] {
        assert_eq!(required(name), (list(&["workspace"]), list(&["workspace"])), "{name}");
    }
    assert_eq!(required("save_idea"), (list(&["text"]), list(&["text"])));

    // A chat of a workspace is no thread: each of the nine is unknown there.
    let chat = w.c.claude_chat().await;
    for name in mine {
        let call = json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": name, "arguments": {"workspace": w.first().workspace_id}}});
        let reply = w.hub(&chat.chat_id, call).await.expect("a reply");
        assert_eq!(reply["error"]["message"].as_str(), Some(format!("unknown tool {name}").as_str()));
    }
    assert!(w.stored(|s| s.open_actions()).is_empty());
}

// ------------------------------------------------- each tool at each level

/// Section 3, the table and rule 8; 5.2 steps 1 and 2: `send` and
/// `start_chat` are a draft where the owner steers and held where Chief
/// steers; `stop_chat` is refused where the owner steers; `start_workspace`
/// is always held. An archived workspace and Chief's own take no action.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_each_tool_at_each_level_and_what_takes_no_action() {
    let w = World::new().await;
    let workspace = w.first();
    let id = workspace.workspace_id.clone();
    let chat = w.chat(&id, "Fix the login").await;
    let place = format!("→ demo / {} / Fix the login", workspace.name);
    assert_eq!(workspace.level, 0, "a workspace that the owner made: You steer");

    for level in [Level::YouSteer, Level::ChiefDrafts] {
        if level != Level::YouSteer {
            w.level(&id, level).await;
        }
        let (answer, draft) = w.act("send", json!({"chat": chat.chat_id, "text": "Add a test."})).await;
        assert_eq!(
            answer,
            format!("Drafted for the owner: he steers this workspace. Tell him the draft waits. It is for {place}."),
            "{level:?}"
        );
        assert_eq!((draft.state(), draft.kind(), draft.runs_at_ms), (State::Draft, Kind::Send, 0));
        let (answer, draft) = w.act("start_chat", json!({"workspace": id, "prompt": "Review the diff."})).await;
        assert_eq!(
            answer,
            format!(
                "Drafted for the owner: he steers this workspace. Tell him the draft waits. It is a new chat in → demo / {}.",
                workspace.name
            )
        );
        assert_eq!(
            (draft.state(), draft.kind(), draft.chat_id.as_str()),
            (State::Draft, Kind::StartChat, "")
        );
        assert_eq!(
            w.refused("stop_chat", json!({"chat": chat.chat_id})).await,
            "The owner steers this workspace.",
            "{level:?}"
        );
    }
    // Nothing of it ran, whatever the clock says.
    w.forward(3_600_000);
    tokio::time::sleep(Duration::from_millis(150)).await;
    let open = w.stored(|s| s.open_actions());
    assert_eq!(open.len(), 4);
    assert!(open.iter().all(|action| action.state() == State::Draft));
    assert!(!w.got().iter().any(|text| text.contains("Add a test.")));

    // Chief steers: each is held, and runs after the hold.
    let steered = w.level(&id, Level::ChiefSteers).await;
    assert_eq!(
        (steered.level(), steered.chief_thread_id.as_str()),
        (Level::ChiefSteers, w.thread.as_str())
    );
    let (answer, send) = w.act("send", json!({"chat": chat.chat_id, "text": "Now add the test."})).await;
    assert_eq!(answer, format!("Held 5 s, then sent to {place}."));
    let (answer, start) = w
        .act("start_chat", json!({"workspace": id, "prompt": "Write the docs.\nOf the login."}))
        .await;
    assert_eq!(
        answer,
        format!(
            "Held 5 s, then a new chat starts in → demo / {}. A wake gives its ID once it has started.",
            workspace.name
        )
    );
    for held in [&send, &start] {
        assert_eq!((held.state(), held.runs_at_ms), (State::Held, w.now() + HOLD), "{held:?}");
        assert_eq!(
            (held.thread_id.as_str(), held.workspace_id.as_str()),
            (w.thread.as_str(), id.as_str())
        );
    }
    w.forward(HOLD);
    for held in [&send, &start] {
        w.ended(&held.action_id, State::Done).await;
    }
    w.agent_got("Now add the test.").await;
    let started = w.action(&start.action_id);
    assert_ne!(started.chat_id, "", "the new chat");
    assert_eq!(started.chat_title, "Write the docs.");
    assert_eq!(
        w.stored(|s| s.chat(&started.chat_id)).expect("the chat").workspace_id,
        id,
        "in the workspace that was named"
    );
    assert_eq!(
        w.agent_got("Write the docs.").await,
        format!("{FROM_CHIEF}\n\nWrite the docs.\nOf the login.")
    );
    // The stop: `interrupt_chat` of a turn that runs, with nothing cancelled.
    w.c.c.turns(&chat.chat_id, 2).await;
    w.c.gate();
    w.c.c.send(&chat.chat_id, "A long task.").await;
    w.c.gated().await;
    w.c.c.send(&chat.chat_id, "It waits in the queue.").await;
    let interrupted = || {
        w.c.c
            .sent(&chat.chat_id)
            .iter()
            .any(|line| line["request"]["subtype"] == "interrupt")
    };
    let (answer, stop) = w.act("stop_chat", json!({"chat": chat.chat_id})).await;
    assert_eq!(answer, format!("Held 5 s, then the turn of {place} is stopped."));
    assert_eq!((stop.state(), stop.kind(), stop.text.as_str()), (State::Held, Kind::StopChat, ""));
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert!(!interrupted(), "not before its time");
    w.forward(HOLD);
    w.ended(&stop.action_id, State::Done).await;
    assert!(interrupted(), "the turn got the interrupt");
    assert_eq!(w.c.c.listed(&chat.chat_id).queued, 1, "nothing was cancelled");
    w.c.go();
    w.agent_got("It waits in the queue.").await;

    // `start_workspace` is always held: it changes no workspace of the owner.
    w.level(&id, Level::YouSteer).await;
    let (answer, new) = w
        .act(
            "start_workspace",
            json!({"project": w.c.c.project.project_id, "prompt": "Build the search."}),
        )
        .await;
    assert_eq!(
        answer,
        "Held 5 s, then a new workspace starts in → demo. A wake gives its IDs once it has started."
    );
    assert_eq!(
        (new.state(), new.kind(), new.workspace_id.as_str(), new.chat_id.as_str()),
        (State::Held, Kind::StartWorkspace, "", "")
    );
    assert_eq!(
        w.decide(&new.action_id, Decision::Undo, None).await.expect("undone").state(),
        State::Undone
    );

    // An archived workspace takes no action (rule 8). Another workspace that
    // Chief steers, with no draft: the engine drops the drafts of a workspace
    // that it sees archived (5.2 step 5), and it may look at it at any time.
    w.level(&id, Level::ChiefSteers).await;
    let other = w.w().workspace(&workspace.project_id).await;
    let other_chat = w.chat(&other.workspace_id, "Fix the logout").await;
    w.level(&other.workspace_id, Level::ChiefSteers).await;
    w.w().set_state(&other.workspace_id, pb::WorkspaceState::Archived);
    let archived = format!(
        "→ demo / {} takes no action: this workspace is archived: restore it first.",
        other.name
    );
    let (other_id, other_chat_id) = (&other.workspace_id, &other_chat.chat_id);
    assert_eq!(w.refused("send", json!({"chat": other_chat_id, "text": "x"})).await, archived);
    assert_eq!(
        w.refused("start_chat", json!({"workspace": other_id, "prompt": "x"})).await,
        archived
    );
    assert_eq!(w.refused("stop_chat", json!({"chat": other_chat_id})).await, archived);
    for name in ["open_pull_request", "push_branch", "merge_pull_request", "archive_workspace"] {
        let arguments = json!({"workspace": other_id, "title": "t", "body": "b"});
        assert_eq!(w.refused(name, arguments).await, archived, "{name}");
    }
    w.w().set_state(other_id, pb::WorkspaceState::Ready);

    // Chief's own workspace takes none either, and Chief's project gets no workspace.
    let own = "This is your own workspace: it takes no action.";
    let home = w.home.workspace_id.clone();
    assert_eq!(w.refused("send", json!({"chat": w.thread, "text": "x"})).await, own);
    assert_eq!(w.refused("stop_chat", json!({"chat": w.thread})).await, own);
    assert_eq!(w.refused("start_chat", json!({"workspace": home, "prompt": "x"})).await, own);
    assert_eq!(
        w.refused("start_workspace", json!({"project": w.home.project_id, "prompt": "x"}))
            .await,
        own
    );
    for name in ["open_pull_request", "push_branch", "merge_pull_request", "archive_workspace"] {
        let arguments = json!({"workspace": home, "title": "t", "body": "b"});
        assert_eq!(w.refused(name, arguments).await, own, "{name}");
    }
    assert!(w.questions().await.is_empty(), "nothing was asked for what takes no action");

    // Step 1: the arguments, the size, and an ID that names nothing.
    assert_eq!(w.refused("send", json!({"chat": chat.chat_id})).await, "text is needed: a text.");
    assert_eq!(w.refused("send", json!({"text": "x"})).await, "chat is needed: a text.");
    let long = "x".repeat(CHIEF_TEXT_MAX_BYTES + 1);
    assert_eq!(
        w.refused("send", json!({"chat": chat.chat_id, "text": long})).await,
        "text is at most 32768 bytes."
    );
    assert_eq!(
        w.refused("start_chat", json!({"workspace": id, "prompt": long})).await,
        "prompt is at most 32768 bytes."
    );
    assert_eq!(
        w.refused("send", json!({"chat": "c9", "text": "x"})).await,
        "No chat c9. Call overview for the IDs."
    );
    assert_eq!(
        w.refused("stop_chat", json!({"chat": "c9"})).await,
        "No chat c9. Call overview for the IDs."
    );
    assert_eq!(
        w.refused("start_chat", json!({"workspace": "w9", "prompt": "x"})).await,
        "No workspace w9. Call overview for the IDs."
    );
    assert_eq!(
        w.refused("start_workspace", json!({"project": "p9", "prompt": "x"})).await,
        "No project p9. Call overview for the IDs."
    );
    assert_eq!(
        w.refused("push_branch", json!({"workspace": "w9"})).await,
        "No workspace w9. Call overview for the IDs."
    );
    assert_eq!(
        w.refused("start_chat", json!({"workspace": id, "prompt": "x", "agent": "nobody"}))
            .await,
        "No agent nobody."
    );
    assert_eq!(
        w.refused(
            "start_workspace",
            json!({"project": w.c.c.project.project_id, "prompt": "x", "model": "not a model"})
        )
        .await,
        "Not a model name: not a model."
    );
    // Only the four drafts and nothing more waits.
    assert!(w.stored(|s| s.open_actions()).iter().all(|action| action.state() == State::Draft));
    assert_eq!(w.stored(|s| s.open_actions()).len(), 4);
}

// ----------------------------------------------------- the hold, the undo

/// 5.2 steps 2 to 4 and 6: a held action is published, runs at its time and
/// not before, as a prompt of the author `chief` whose text starts with the
/// line of Chief; an undo keeps it from running.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_a_held_message_runs_at_its_time_and_not_before() {
    let w = World::new().await;
    let workspace = w.first();
    let chat = w.chat(&workspace.workspace_id, "Fix the login").await;
    w.level(&workspace.workspace_id, Level::ChiefSteers).await;

    let (answer, held) = w
        .act("send", json!({"chat": chat.chat_id, "text": "Add a test.\nThen stop."}))
        .await;
    assert_eq!(
        answer,
        format!("Held 5 s, then sent to → demo / {} / Fix the login.", workspace.name)
    );
    let expected = pb::ChiefAction {
        action_id: held.action_id.clone(),
        thread_id: w.thread.clone(),
        kind: Kind::Send as i32,
        state: State::Held as i32,
        project_id: workspace.project_id.clone(),
        workspace_id: workspace.workspace_id.clone(),
        chat_id: chat.chat_id.clone(),
        project_name: "demo".into(),
        workspace_name: workspace.name.clone(),
        chat_title: "Fix the login".into(),
        text: "Add a test.\nThen stop.".into(),
        created_ms: T0,
        runs_at_ms: T0 + HOLD,
        ..Default::default()
    };
    assert_eq!(held, expected);
    assert_eq!(w.shown(), std::slice::from_ref(&held.action_id), "the snapshot holds what is held");

    // One millisecond before its time: nothing ran.
    w.forward(HOLD - 1);
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(w.action(&held.action_id), expected);
    assert!(!w.got().iter().any(|text| text.contains("Add a test.")));

    // At its time it runs.
    w.forward(1);
    let done = w.ended(&held.action_id, State::Done).await;
    assert_eq!(
        done,
        pb::ChiefAction {
            state: State::Done as i32,
            ended_ms: T0 + HOLD,
            ..expected.clone()
        }
    );
    assert_eq!(w.agent_got("Add a test.").await, format!("{FROM_CHIEF}\n\nAdd a test.\nThen stop."));
    assert_eq!(w.authors(&chat.chat_id, "Add a test.").await, ["chief"]);
    until("the action leaves the snapshot", || w.shown().is_empty()).await;

    // An undo: it never runs, whatever the clock says after.
    let (_, undone) = w.act("send", json!({"chat": chat.chat_id, "text": "Never sent."})).await;
    let answer = w.decide(&undone.action_id, Decision::Undo, None).await.expect("undone");
    assert_eq!((answer.state(), answer.ended_ms), (State::Undone, w.now()));
    assert_eq!(w.action(&undone.action_id), answer);
    assert!(w.shown().is_empty());
    w.forward(10 * HOLD);
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(w.action(&undone.action_id).state(), State::Undone);
    assert!(!w.got().iter().any(|text| text.contains("Never sent.")));
    assert!(w.authors(&chat.chat_id, "Never sent.").await.is_empty());

    // A message to a chat whose turn runs waits in its queue (rule 6): the
    // turn is not interrupted.
    w.c.gate();
    w.c.c.send(&chat.chat_id, "A long task.").await;
    w.c.gated().await;
    let (_, queued) = w.act("send", json!({"chat": chat.chat_id, "text": "After your turn."})).await;
    w.forward(HOLD);
    w.ended(&queued.action_id, State::Done).await;
    w.c.c
        .wait_listed(&chat.chat_id, "the prompt of Chief waits", |listed| listed.queued == 1)
        .await;
    assert!(!w.got().iter().any(|text| text.contains("After your turn.")));
    assert!(
        !w.c.c
            .sent(&chat.chat_id)
            .iter()
            .any(|line| line["request"]["subtype"] == "interrupt")
    );
    w.c.go();
    assert_eq!(w.agent_got("After your turn.").await, format!("{FROM_CHIEF}\n\nAfter your turn."));

    // The owner takes the workspace back while a message is held: it is
    // not sent into a workspace that he steers.
    let (_, late) = w.act("send", json!({"chat": chat.chat_id, "text": "Too late."})).await;
    let (_, stop) = w.act("stop_chat", json!({"chat": chat.chat_id})).await;
    w.level(&workspace.workspace_id, Level::YouSteer).await;
    w.forward(HOLD);
    for action in [&late, &stop] {
        let failed = w.ended(&action.action_id, State::Failed).await;
        assert_eq!(failed.problem, "The owner steers this workspace.");
    }
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert!(w.authors(&chat.chat_id, "Too late.").await.is_empty());
}

// -------------------------------------------------- a draft and a decision

/// 5.2 step 5: a draft sent as written has the author `chief` and Chief's
/// line; one that the owner changed is his own prompt; a dropped one never
/// runs. A draft of a new chat makes the chat when it is sent.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_a_draft_is_sent_changed_or_dropped_by_the_owner() {
    let w = World::new().await;
    let workspace = w.first();
    let id = workspace.workspace_id.clone();
    let chat = w.chat(&id, "Fix the login").await;
    let send = |words: &str| json!({"chat": chat.chat_id, "text": words});

    // As Chief wrote it.
    let (_, draft) = w.act("send", send("Rename the button.")).await;
    assert_eq!(w.shown(), std::slice::from_ref(&draft.action_id), "the snapshot holds a draft");
    let sent = w.decide(&draft.action_id, Decision::Send, None).await.expect("sent");
    assert_eq!(
        (sent.state(), sent.ended_ms, sent.text.as_str()),
        (State::Done, w.now(), "Rename the button.")
    );
    assert_eq!(
        w.agent_got("Rename the button.").await,
        format!("{FROM_CHIEF}\n\nRename the button.")
    );
    assert_eq!(w.authors(&chat.chat_id, "Rename the button.").await, ["chief"]);
    assert!(w.shown().is_empty());

    // The same text sent back by the app is Chief's text still.
    let (_, same) = w.act("send", send("Keep the colour.")).await;
    let sent = w
        .decide(&same.action_id, Decision::Send, Some("Keep the colour."))
        .await
        .expect("sent");
    assert_eq!(sent.state(), State::Done);
    assert_eq!(w.agent_got("Keep the colour.").await, format!("{FROM_CHIEF}\n\nKeep the colour."));
    assert_eq!(w.authors(&chat.chat_id, "Keep the colour.").await, ["chief"]);

    // Changed by the owner: his prompt, with no line of Chief.
    let (_, changed) = w.act("send", send("Make it blue.")).await;
    let empty = w
        .decide(&changed.action_id, Decision::Send, Some(""))
        .await
        .expect_err("an empty text");
    assert_eq!(empty.code, ErrorCode::InvalidArgument as i32);
    assert_eq!(w.action(&changed.action_id).state(), State::Draft, "the draft stays");
    let sent = w
        .decide(&changed.action_id, Decision::Send, Some("Make it green."))
        .await
        .expect("sent");
    assert_eq!((sent.state(), sent.text.as_str()), (State::Done, "Make it green."));
    assert_eq!(w.agent_got("Make it green.").await, "Make it green.");
    assert_eq!(w.authors(&chat.chat_id, "Make it green.").await, [""]);
    assert!(!w.got().iter().any(|text| text.contains("Make it blue.")));

    // Dropped.
    let (_, dropped) = w.act("send", send("Delete the tests.")).await;
    let answer = w.decide(&dropped.action_id, Decision::Drop, None).await.expect("dropped");
    assert_eq!((answer.state(), answer.ended_ms), (State::Dropped, w.now()));
    assert_eq!(w.action(&dropped.action_id), answer);
    assert!(w.shown().is_empty());
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert!(w.authors(&chat.chat_id, "Delete the tests.").await.is_empty());

    // A draft of a new chat: the chat is made when the owner sends it.
    let chats_before = w.stored(|s| s.chats_of(&id)).len();
    let (_, start) = w.act("start_chat", json!({"workspace": id, "prompt": "Review the diff."})).await;
    assert_eq!(w.stored(|s| s.chats_of(&id)).len(), chats_before, "no chat for a draft");
    let started = w
        .decide(&start.action_id, Decision::Send, Some("Review the diff, file by file."))
        .await
        .expect("sent");
    assert_eq!(started.state(), State::Done);
    assert_eq!(w.stored(|s| s.chats_of(&id)).len(), chats_before + 1);
    assert_eq!(started.chat_title, "Review the diff, file by file.");
    assert_eq!(w.agent_got("file by file").await, "Review the diff, file by file.");
    assert_eq!(w.authors(&started.chat_id, "file by file").await, [""]);

    // A sent draft is not sent twice, and a dropped one not at all.
    for done in [&draft.action_id, &dropped.action_id] {
        let again = w.decide(done, Decision::Send, None).await.expect_err("decided already");
        assert_eq!(again.code, ErrorCode::FailedPrecondition as i32);
    }
    assert_eq!(
        w.got().iter().filter(|text| text.contains("Rename the button.")).count(),
        1,
        "sent once"
    );
}

/// 5.2 step 5: every pair of a state and a decision other than the three is
/// `FAILED_PRECONDITION`, and changes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_every_wrong_pair_of_state_and_decision_is_refused() {
    let w = World::new().await;
    let chat = w.chat(&w.first().workspace_id, "Fix the login").await;
    let states = [State::Held, State::Draft, State::Done, State::Undone, State::Dropped, State::Failed];
    let decisions = [Decision::Undo, Decision::Send, Decision::Drop];
    let mut refused = 0;
    for state in states {
        for decision in decisions {
            if matches!(
                (state, decision),
                (State::Held, Decision::Undo) | (State::Draft, Decision::Send | Decision::Drop)
            ) {
                continue;
            }
            // Held far in the future: no task holds it, and none would run it.
            let action = w.put(state, Kind::Send, &chat, "Never sent.", T0 + 3_600_000);
            let error = w.decide(&action.action_id, decision, None).await.expect_err("a wrong pair");
            assert_eq!(
                (error.code, error.message.as_str()),
                (
                    ErrorCode::FailedPrecondition as i32,
                    "Only a held action is undone, and only a draft is sent or dropped."
                ),
                "{state:?} {decision:?}"
            );
            assert_eq!(w.action(&action.action_id), action, "{state:?} {decision:?}: nothing changed");
            refused += 1;
        }
    }
    assert_eq!(refused, 15);
    assert!(!w.got().iter().any(|text| text.contains("Never sent.")));

    // An action that is not there, and a decision that the schema does not name.
    let missing = w.decide(&new_id(), Decision::Undo, None).await.expect_err("no action");
    assert_eq!(missing.code, ErrorCode::NotFound as i32);
    let draft = w.put(State::Draft, Kind::Send, &chat, "Never sent.", 0);
    for decision in [Decision::Unspecified as i32, 9] {
        let decide = Body::DecideChiefAction(pb::DecideChiefAction {
            action_id: draft.action_id.clone(),
            decision,
            text: None,
        });
        let error = w.run(decide).await.expect_err("no decision");
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    }
    // The command line never decides: an agent of a workspace can run it.
    let decide = Body::DecideChiefAction(pb::DecideChiefAction {
        action_id: draft.action_id.clone(),
        decision: Decision::Send as i32,
        text: None,
    });
    let error = w.cli(decide).await.expect_err("the command line");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, "Use the app.")
    );
    assert_eq!(w.action(&draft.action_id), draft);
}

/// 5.2 step 5 and 8: a draft whose workspace was archived is dropped by the
/// engine, when the workspace is archived and when the owner sends it; at
/// most `CHIEF_DRAFTS_MAX` drafts wait.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_a_draft_of_an_archived_workspace_is_dropped_and_drafts_have_a_limit() {
    let w = World::new().await;
    let workspace = w.first();
    let id = workspace.workspace_id.clone();
    let chat = w.chat(&id, "Fix the login").await;

    // The owner sends a draft of a workspace that was archived meanwhile.
    let (_, late) = w.act("send", json!({"chat": chat.chat_id, "text": "Too late."})).await;
    w.w().set_state(&id, pb::WorkspaceState::Archived);
    let dropped = w.decide(&late.action_id, Decision::Send, None).await.expect("answered");
    assert_eq!((dropped.state(), dropped.ended_ms), (State::Dropped, w.now()));
    assert_eq!(w.action(&late.action_id), dropped);
    w.w().set_state(&id, pb::WorkspaceState::Ready);

    // The engine drops the drafts of a workspace when it archives it.
    let (_, first) = w.act("send", json!({"chat": chat.chat_id, "text": "One."})).await;
    let (_, second) = w.act("start_chat", json!({"workspace": id, "prompt": "Two."})).await;
    let other = w.w().workspace(&workspace.project_id).await;
    let (_, kept) = w
        .act("start_chat", json!({"workspace": other.workspace_id, "prompt": "Three."}))
        .await;
    let preview = match w.run(Body::PreviewArchive(pb::PreviewArchive { workspace_id: id.clone() })).await {
        Ok(Outcome::ArchivePreview(preview)) => preview,
        other => panic!("preview_archive: {other:?}"),
    };
    let archive = Body::ArchiveWorkspace(pb::ArchiveWorkspace {
        workspace_id: id.clone(),
        choices: preview
            .lost
            .iter()
            .map(|lost| pb::ArchiveChoice {
                path: lost.path.clone(),
                choice: pb::LostChoice::Keep as i32,
            })
            .collect(),
    });
    let archived = w.run(archive).await;
    assert!(matches!(archived, Ok(Outcome::Workspace(_))), "{archived:?}");
    for draft in [&first, &second] {
        w.ended(&draft.action_id, State::Dropped).await;
    }
    assert_eq!(
        w.action(&kept.action_id).state(),
        State::Draft,
        "the draft of another workspace stays"
    );
    assert_eq!(w.shown(), std::slice::from_ref(&kept.action_id));
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert!(!w.got().iter().any(|text| text.contains("One.") || text.contains("Too late.")));

    // The limit: with 50 drafts, one more is refused; a held action is not a draft.
    assert_eq!(CHIEF_DRAFTS_MAX, 50);
    let other_chat = w.chat(&other.workspace_id, "Other work").await;
    for n in 1..CHIEF_DRAFTS_MAX - 1 {
        w.put(State::Draft, Kind::Send, &other_chat, &format!("Draft {n}."), 0);
    }
    let draft = json!({"chat": other_chat.chat_id, "text": "The last that fits."});
    w.act("send", draft.clone()).await;
    assert_eq!(w.stored(|s| s.open_actions()).len(), CHIEF_DRAFTS_MAX);
    assert_eq!(w.refused("send", draft.clone()).await, "Too many drafts wait for the owner.");
    assert_eq!(
        w.refused("start_chat", json!({"workspace": other.workspace_id, "prompt": "x"}))
            .await,
        "Too many drafts wait for the owner."
    );
    assert_eq!(w.stored(|s| s.open_actions()).len(), CHIEF_DRAFTS_MAX);
    let (_, held) = w
        .act(
            "start_workspace",
            json!({"project": workspace.project_id, "prompt": "Held, not drafted."}),
        )
        .await;
    assert_eq!(held.state(), State::Held);
    w.decide(&held.action_id, Decision::Undo, None).await.expect("undone");
    // A draft that leaves makes room.
    w.decide(&kept.action_id, Decision::Drop, None).await.expect("dropped");
    w.act("send", draft).await;
}

// ------------------------------------------------------------- a restart

/// 5.2 step 7: an engine that restarts runs a held action whose time
/// passed, holds one whose time is to come until then, and keeps a draft.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_a_restart_runs_what_was_due_and_holds_the_rest() {
    let mut w = World::new().await;
    let workspace = w.first();
    let chat = w.chat(&workspace.workspace_id, "Fix the login").await;
    w.level(&workspace.workspace_id, Level::ChiefSteers).await;
    // The clock of a new engine is the clock of the host.
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("the clock")
        .as_millis() as u64;
    let due = w.put(State::Held, Kind::Send, &chat, "It was due.", now - 1_000);
    let later = w.put(State::Held, Kind::Send, &chat, "It comes later.", now + 3_600_000);
    let draft = w.put(State::Draft, Kind::Send, &chat, "It waits for the owner.", 0);
    // Two starts that the engine left in the middle: each had made its
    // workspace, and no chat yet. One workspace is still Chief's, the
    // owner took the other back.
    let project_id = workspace.project_id.clone();
    let (still, taken_back) = (w.w().workspace(&project_id).await, w.w().workspace(&project_id).await);
    w.level(&still.workspace_id, Level::ChiefSteers).await;
    let middle = |made: &pb::Workspace, words: &str| {
        let action = pb::ChiefAction {
            action_id: new_id(),
            thread_id: w.thread.clone(),
            kind: Kind::StartWorkspace as i32,
            state: State::Held as i32,
            project_id: project_id.clone(),
            project_name: "demo".into(),
            workspace_id: made.workspace_id.clone(),
            text: words.to_string(),
            created_ms: now - 6_000,
            runs_at_ms: now - 1_000,
            ..Default::default()
        };
        w.stored(|s| s.put_chief_action(&action));
        action
    };
    let goes_on = middle(&still, "Go on with the search.");
    let stops = middle(&taken_back, "Never started.");
    let workspaces_before = w.stored(|s| s.workspaces_of(&project_id)).len();

    w.c.c.w.restart(true).await;
    let ran = w.ended(&due.action_id, State::Done).await;
    assert!(ran.ended_ms >= now, "{ran:?}");
    assert_eq!(w.agent_got("It was due.").await, format!("{FROM_CHIEF}\n\nIt was due."));
    assert_eq!(w.authors(&chat.chat_id, "It was due.").await, ["chief"]);
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(w.action(&later.action_id), later, "not before its time");
    assert_eq!(w.action(&draft.action_id), draft, "a draft stays");
    let mut shown = w.shown();
    shown.sort();
    let mut open = vec![later.action_id.clone(), draft.action_id.clone()];
    open.sort();
    assert_eq!(shown, open, "the snapshot of the new engine");

    // The one that was armed runs when its time comes.
    w.w().engine.set_chief_clock(Some(now + 3_600_000 - 1));
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(w.action(&later.action_id).state(), State::Held);
    w.w().engine.set_chief_clock(Some(now + 3_600_000));
    w.ended(&later.action_id, State::Done).await;
    w.agent_got("It comes later.").await;
    // Each ran once.
    w.c.c
        .wait_listed(&chat.chat_id, "the chat is idle", |listed| {
            listed.queued == 0 && listed.state() == pb::SessionState::Idle
        })
        .await;
    for words in ["It was due.", "It comes later."] {
        assert_eq!(w.got().iter().filter(|text| text.contains(words)).count(), 1, "{words}");
    }
    assert_eq!(w.action(&draft.action_id), draft);
    // The draft is still the owner's to send.
    let sent = w.decide(&draft.action_id, Decision::Send, None).await.expect("sent");
    assert_eq!(sent.state(), State::Done);
    w.agent_got("It waits for the owner.").await;

    // The start that was left in the middle went on in its workspace: one
    // chat with the prompt, no second workspace, and no level set again.
    let went_on = w.ended(&goes_on.action_id, State::Done).await;
    assert_eq!(
        (went_on.workspace_id.as_str(), went_on.workspace_name.as_str()),
        (still.workspace_id.as_str(), still.name.as_str())
    );
    let chats = w.stored(|s| s.chats_of(&still.workspace_id));
    assert_eq!(chats.len(), 1, "{chats:?}");
    assert_eq!(went_on.chat_id, chats[0].chat_id);
    assert_eq!(
        w.agent_got("Go on with the search.").await,
        format!("{FROM_CHIEF}\n\nGo on with the search.")
    );
    // The one whose workspace the owner took back did not: no chat, and his level stays.
    let stopped = w.ended(&stops.action_id, State::Failed).await;
    assert_eq!(stopped.problem, "The owner steers this workspace.");
    assert!(w.stored(|s| s.chats_of(&taken_back.workspace_id)).is_empty());
    assert_eq!(w.w().stored_workspace(&taken_back.workspace_id).level, 0);
    assert_eq!(
        w.stored(|s| s.workspaces_of(&project_id)).len(),
        workspaces_before,
        "no workspace was made twice"
    );
}

// ---------------------------------------------------------------- rule 7

/// Section 3 rule 7: after `CHIEF_STEER_SENDS_MAX` messages in one
/// workspace with no prompt of the owner there, `send` is refused; the
/// count is the same after a restart; a prompt of the owner in any chat of
/// the workspace sets it to 0.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_thirty_messages_with_no_word_of_the_owner_and_send_is_refused() {
    assert_eq!(CHIEF_STEER_SENDS_MAX, 30);
    let mut w = World::new().await;
    let workspace = w.first();
    let id = workspace.workspace_id.clone();
    w.level(&id, Level::ChiefSteers).await;
    // Three chats: a chat keeps at most 20 prompts that wait.
    let mut chats = Vec::new();
    for n in 1..=3 {
        chats.push(w.chat(&id, &format!("Task {n}")).await);
    }
    let refusal = "Ask the owner: you sent 30 messages here with no word from him.";
    let send = |chat: &pb::Chat, words: &str| json!({"chat": chat.chat_id, "text": words});

    let mut held = Vec::new();
    for n in 0..CHIEF_STEER_SENDS_MAX {
        let (_, action) = w.act("send", send(&chats[n % 3], &format!("Message {n}."))).await;
        held.push(action);
    }
    // Thirty are held and none ran yet: one more is refused already.
    assert_eq!(w.refused("send", send(&chats[0], "One too many.")).await, refusal);
    // Another workspace has its own count.
    let other = w.w().workspace(&workspace.project_id).await;
    let other_chat = w.chat(&other.workspace_id, "Other work").await;
    w.act("send", send(&other_chat, "A draft elsewhere.")).await;

    w.forward(HOLD);
    for action in &held {
        w.ended(&action.action_id, State::Done).await;
    }
    // Thirty ran: refused, in each chat of the workspace.
    for chat in &chats {
        assert_eq!(w.refused("send", send(chat, "One too many.")).await, refusal);
    }

    // The count is read from the store: it is the same after a restart.
    w.c.c.w.restart(true).await;
    w.w().engine.set_chief_clock(Some(w.now()));
    assert_eq!(w.refused("send", send(&chats[0], "One too many.")).await, refusal);

    // The owner writes in a chat of the workspace: the count is 0.
    w.c.c.send(&chats[2].chat_id, "Go on, Chief.").await;
    let (_, again) = w.act("send", send(&chats[0], "After his word.")).await;
    assert_eq!(again.state(), State::Held);
    w.forward(HOLD);
    w.ended(&again.action_id, State::Done).await;
    // And 29 more go, then no more.
    let mut more = Vec::new();
    for n in 1..CHIEF_STEER_SENDS_MAX {
        let (_, action) = w.act("send", send(&chats[n % 3], &format!("More {n}."))).await;
        more.push(action);
    }
    assert_eq!(w.refused("send", send(&chats[0], "One too many.")).await, refusal);
    // An undo gives one back: a message that never ran does not count.
    w.decide(&more[0].action_id, Decision::Undo, None).await.expect("undone");
    let (_, last) = w.act("send", send(&chats[0], "In its place.")).await;
    assert_eq!(w.refused("send", send(&chats[0], "One too many.")).await, refusal);
    w.decide(&last.action_id, Decision::Undo, None).await.expect("undone");
    for action in &more[1..] {
        w.decide(&action.action_id, Decision::Undo, None).await.expect("undone");
    }
    assert!(!w.got().iter().any(|text| text.contains("One too many.")));
}

// ------------------------------------------------------- start_workspace

/// Section 3 rule 1 and 5.2 step 4: `start_workspace` gives a workspace at
/// "Chief steers" with this thread, and a chat that got the prompt from
/// Chief. Only a git project that is not Chief's gets one.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_start_workspace_gives_a_workspace_that_chief_steers() {
    let w = World::new().await;
    let project = w.c.c.project.clone();
    let before: HashSet<String> = w
        .stored(|s| s.workspaces_of(&project.project_id))
        .into_iter()
        .map(|workspace| workspace.workspace_id)
        .collect();

    let start = json!({"project": project.project_id, "prompt": "Build the search.\nWith tests.", "agent": "claude"});
    let (answer, held) = w.act("start_workspace", start).await;
    assert_eq!(
        answer,
        "Held 5 s, then a new workspace starts in → demo. A wake gives its IDs once it has started."
    );
    assert_eq!(
        (held.project_name.as_str(), held.workspace_name.as_str(), held.chat_title.as_str()),
        ("demo", "", "")
    );
    assert_eq!(
        (held.agent.as_str(), held.text.as_str()),
        ("claude", "Build the search.\nWith tests.")
    );
    // Nothing is made while it is held.
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert_eq!(w.stored(|s| s.workspaces_of(&project.project_id)).len(), before.len());

    w.forward(HOLD);
    let done = w.ended(&held.action_id, State::Done).await;
    let made: Vec<pb::Workspace> = w
        .stored(|s| s.workspaces_of(&project.project_id))
        .into_iter()
        .filter(|workspace| !before.contains(&workspace.workspace_id))
        .collect();
    assert_eq!(made.len(), 1, "one new workspace");
    let new = &made[0];
    assert_eq!(done.workspace_id, new.workspace_id);
    assert_eq!(
        (new.state(), new.level(), new.chief_thread_id.as_str()),
        (pb::WorkspaceState::Ready, Level::ChiefSteers, w.thread.as_str())
    );
    assert_eq!(done.workspace_name, new.name);
    assert_ne!(new.name, "");
    // As a client sees it.
    let shown = w.shown_workspace(&new.workspace_id);
    assert_eq!(
        (shown.state(), shown.level(), shown.chief_thread_id.as_str(), shown.name.as_str()),
        (pb::WorkspaceState::Ready, Level::ChiefSteers, w.thread.as_str(), new.name.as_str())
    );
    // Its chat, with the prompt from Chief.
    let chats = w.stored(|s| s.chats_of(&new.workspace_id));
    assert_eq!(chats.len(), 1);
    assert_eq!(
        (done.chat_id.as_str(), chats[0].agent.as_str()),
        (chats[0].chat_id.as_str(), "claude")
    );
    assert_eq!(done.chat_title, "Build the search.");
    assert_eq!(
        w.agent_got("Build the search.").await,
        format!("{FROM_CHIEF}\n\nBuild the search.\nWith tests.")
    );
    assert_eq!(w.authors(&done.chat_id, "Build the search.").await, ["chief"]);
    // Chief steers there: a message is held, not drafted.
    let (_, next) = w.act("send", json!({"chat": done.chat_id, "text": "And the docs."})).await;
    assert_eq!(next.state(), State::Held);
    // The first workspace of the owner is as it was.
    assert_eq!(w.first().level, 0);

    // A plain folder has one workspace, and it gets no second one.
    let folder = w.w().top.join("home/Code/notes");
    write(&folder.join("notes.txt"), "plain\n");
    let plain = w.w().open(&folder).await;
    assert_eq!(plain.kind, pb::ProjectKind::Folder as i32);
    assert_eq!(
        w.refused("start_workspace", json!({"project": plain.project_id, "prompt": "x"}))
            .await,
        "→ notes is a plain folder: it has one workspace, and it cannot get more."
    );
}

// --------------------------------------------------- the four that ask

/// 5.2, the four tools that ask: each asks in the thread at every call,
/// with a title and the whole of what will happen, and offers Allow once
/// and Deny only: in the mode `AUTO`, with the tool state `ALWAYS`, at the
/// level "You steer". A Deny changes nothing; "always" is no answer.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_the_four_tools_that_cannot_be_undone_ask_every_time() {
    let mut w = World::asking().await;
    w.on_github();
    let workspace = w.first();
    let id = workspace.workspace_id.clone();
    let (name, branch) = (workspace.name.clone(), workspace.branch.clone());
    commit_in(&w.w().folder(&id), "login.txt");
    write(&w.w().folder(&id).join("debug.log"), "boom");
    assert_eq!(workspace.level, 0, "the owner steers: these four do not look at the level");

    // The mode AUTO for the agent of the thread, and the state ALWAYS for each tool.
    let auto = Body::SetApprovalMode(pb::SetApprovalMode {
        agent: "claude".into(),
        mode: pb::ApprovalMode::Auto as i32,
    });
    assert!(matches!(w.run(auto).await, Ok(Outcome::ApprovalModes(_))));
    let organization = w.c.c.project.organization_id.clone();
    let four = ["push_branch", "open_pull_request", "merge_pull_request", "archive_workspace"];
    // The app cannot give one of them the state ALWAYS.
    for tool in four {
        let always = Body::SetToolState(pb::SetToolState {
            organization_id: organization.clone(),
            workspace_id: String::new(),
            key: format!("hub:{tool}"),
            state: pb::ToolState::Always as i32,
        });
        let error = w.run(always).await.expect_err("always");
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{tool}");
    }
    // Rows that say so all the same, for the organization and for the
    // workspace of the thread, read by the engine at its start: they
    // change nothing.
    let home = w.home.workspace_id.clone();
    for (scope, tool) in [("", four[0]), ("", four[1]), ("", four[2]), ("", four[3]), (home.as_str(), four[0])] {
        let row = bastion_store::ToolStateRow {
            organization_id: organization.clone(),
            workspace_id: scope.to_string(),
            key: format!("hub:{tool}"),
            state: "always".to_string(),
            changed_ms: 1_000,
        };
        w.stored(|s| s.set_tool_state(&row));
    }
    w.c.c.w.restart(true).await;
    let w = &w;
    let always_rows = || {
        let mut rows: Vec<(String, String, String)> = w
            .stored(|s| s.tool_states())
            .into_iter()
            .map(|row| (row.workspace_id, row.key, row.state))
            .collect();
        rows.sort();
        rows
    };
    let rows_before = always_rows();
    w.open_turn().await;
    let once_or_deny = vec![pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32];
    let check = |asked: &pb::ApprovalRequested, tool: &str, title: &str, words: &str| {
        assert_eq!(asked.tool_name, format!("mcp__bastion__{tool}"));
        assert_eq!((asked.title.as_str(), asked.description.as_str()), (title, words), "{tool}");
        assert_eq!(asked.options, once_or_deny, "{tool}: Allow once and Deny only");
        assert_eq!(asked.server, "bastion");
        assert!(asked.choices.is_empty());
    };

    // ---- push_branch
    let push = json!({"workspace": id});
    // Card E3010 (5.2, "What the yes is for"): the words name the commit.
    let short = git(&w.w().folder(&id), &["rev-parse", "--short", "HEAD"]).trim().to_string();
    let at = format!("at commit {short} \"login.txt\"");
    let push_words = format!("Push the branch {branch} of demo / {name} to origin {at}, with no force.");
    // "Always" is no answer: it is refused, nothing is written, and the question still waits.
    let call = w.tool("push_branch", push.clone());
    let answers = async {
        let asked = w.question(&[]).await;
        check(&asked, "push_branch", "Push a branch", &push_words);
        assert_eq!(serde_json::from_str::<Value>(&asked.input_json).expect("JSON"), push);
        let always = w.run(w.answer(&asked.request_id, pb::ApprovalOption::AllowAlways, "")).await;
        assert_eq!(always.expect_err("always").code, ErrorCode::InvalidArgument as i32);
        // The command line cannot answer for the owner.
        let cli = w.cli(w.answer(&asked.request_id, pb::ApprovalOption::AllowOnce, "")).await;
        assert_eq!(cli.expect_err("the command line").message, "Use the app.");
        tokio::time::sleep(Duration::from_millis(150)).await;
        assert_eq!(w.question(&[]).await.request_id, asked.request_id, "it still waits");
        assert_eq!(w.at_origin(&branch), None, "nothing was pushed");
        let denied = w.run(w.answer(&asked.request_id, pb::ApprovalOption::Deny, "Not now.")).await;
        assert!(matches!(denied, Ok(Outcome::Done(_))));
    };
    let ((text, is_error), ()) = tokio::join!(call, answers);
    assert_eq!((text.as_str(), is_error), ("The owner denied this tool call.\nNot now.", true));
    assert_eq!(w.at_origin(&branch), None, "a Deny changes nothing");
    assert_eq!(always_rows(), rows_before, "no row was written");
    // Asked again at the next call, and it runs after an Allow once.
    let (asked, text, is_error) = w.asked("push_branch", push.clone(), pb::ApprovalOption::AllowOnce).await;
    check(&asked, "push_branch", "Push a branch", &push_words);
    assert_eq!(
        (text, is_error),
        (format!("Pushed the branch of → demo / {name}. It has no open pull request."), false)
    );
    let head = git(&w.w().folder(&id), &["rev-parse", "HEAD"]).trim().to_string();
    assert_eq!(w.at_origin(&branch), Some(head));
    // And again: an Allow once is for once.
    let (asked, _, is_error) = w.asked("push_branch", push.clone(), pb::ApprovalOption::AllowOnce).await;
    check(&asked, "push_branch", "Push a branch", &push_words);
    assert!(!is_error);
    assert_eq!(w.questions().await.len(), 3, "one question for each call");

    // ---- open_pull_request
    let open = json!({"workspace": id, "title": "Fix the login", "body": "It closes the session."});
    let open_words = format!(
        "Open a pull request \"Fix the login\" for the branch {branch} of demo / {name} {at} into main. The branch is pushed to origin first, with no force. Its body:\n```text\nIt closes the session.\n```"
    );
    let (asked, text, is_error) = w.asked("open_pull_request", open.clone(), pb::ApprovalOption::Deny).await;
    check(&asked, "open_pull_request", "Open a pull request", &open_words);
    assert_eq!(serde_json::from_str::<Value>(&asked.input_json).expect("JSON"), open);
    assert_eq!((text.as_str(), is_error), ("The owner denied this tool call.", true));
    assert!(w.gh_calls("[pr][create]").is_empty(), "a Deny changes nothing");
    write(&w.gh.join("create.out"), "https://github.com/acme/app/pull/42\n");
    write(
        &w.gh.join("view.json"),
        r#"{"number":42,"url":"https://github.com/acme/app/pull/42","state":"OPEN","isDraft":false,"statusCheckRollup":[]}"#,
    );
    let (asked, text, is_error) = w.asked("open_pull_request", open.clone(), pb::ApprovalOption::AllowOnce).await;
    check(&asked, "open_pull_request", "Open a pull request", &open_words);
    assert_eq!(
        (text, is_error),
        (
            format!("Opened pull request #42 of → demo / {name}: https://github.com/acme/app/pull/42"),
            false
        )
    );
    let created = w.gh_calls("[pr][create]");
    assert_eq!(created.len(), 1, "{created:?}");
    assert!(
        created[0].starts_with(&format!(
            "[pr][create][--repo][acme/app][--base][main][--head][{branch}][--title=Fix the login][--body-file]"
        )),
        "{created:?}"
    );
    // A title that cannot be one is refused before the owner is asked.
    let asked_so_far = w.questions().await.len();
    assert_eq!(
        w.refused("open_pull_request", json!({"workspace": id, "title": "Two\nlines", "body": "b"}))
            .await,
        "title is one line of at most 256 characters."
    );
    assert_eq!(
        w.refused("open_pull_request", json!({"workspace": id, "body": "No title."})).await,
        "title is needed: a text."
    );
    assert_eq!(
        w.refused("open_pull_request", json!({"workspace": id, "title": "No body"})).await,
        "body is needed: a text."
    );

    // ---- merge_pull_request
    let merge = json!({"workspace": id});
    assert_eq!(
        w.refused("merge_pull_request", merge.clone()).await,
        format!("→ demo / {name} has no open pull request.")
    );
    w.pull_request(&branch);
    assert_eq!(
        w.refused("merge_pull_request", merge.clone()).await,
        "The settings of the repository allow no merge method."
    );
    assert_eq!(w.questions().await.len(), asked_so_far, "nothing was asked for what cannot run");
    write(
        &w.gh.join("repo.json"),
        r#"{"mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":false,"viewerDefaultMergeMethod":"SQUASH"}"#,
    );
    // The head of the script's pull request is no commit of the workspace: its whole SHA.
    let merge_words = format!("Merge PR #42 \"Fix the login\" of demo / {name} (branch {branch}, commit {HEAD}) into main, with a squash.");
    let (asked, text, is_error) = w.asked("merge_pull_request", merge.clone(), pb::ApprovalOption::Deny).await;
    check(&asked, "merge_pull_request", "Merge a pull request", &merge_words);
    assert_eq!((text.as_str(), is_error), ("The owner denied this tool call.", true));
    assert!(w.gh_calls("[pr][merge]").is_empty(), "a Deny changes nothing");
    // GitHub says no: Chief gets why.
    write(&w.gh.join("pr-merge.status"), "1");
    write(
        &w.gh.join("pr-merge.stderr"),
        "X Pull request #42 is not mergeable: the base branch policy prohibits the merge.\n",
    );
    let (asked, text, is_error) = w.asked("merge_pull_request", merge.clone(), pb::ApprovalOption::AllowOnce).await;
    check(&asked, "merge_pull_request", "Merge a pull request", &merge_words);
    assert_eq!(
        (text.as_str(), is_error),
        (
            "GitHub said: X Pull request #42 is not mergeable: the base branch policy prohibits the merge.",
            true
        )
    );
    std::fs::remove_file(w.gh.join("pr-merge.status")).expect("remove");
    let (asked, text, is_error) = w.asked("merge_pull_request", merge.clone(), pb::ApprovalOption::AllowOnce).await;
    check(&asked, "merge_pull_request", "Merge a pull request", &merge_words);
    assert_eq!((text, is_error), (format!("Merged PR #42 of → demo / {name} into main."), false));
    let merged = w.gh_calls("[pr][merge]");
    // The method of the repository, and the commit that the owner was asked about.
    let expected = format!("[pr][merge][42][--repo][acme/app][--squash][--match-head-commit][{HEAD}]");
    assert_eq!(merged, [expected.clone(), expected]);
    // A push of a branch that has a pull request says so.
    let (asked, _, _) = w.asked("push_branch", push.clone(), pb::ApprovalOption::Deny).await;
    check(
        &asked,
        "push_branch",
        "Push a branch",
        &format!("{push_words} Its open PR #42 \"Fix the login\" merges into main."),
    );

    // ---- archive_workspace
    let archive = json!({"workspace": id});
    // What the archive stops is what its preview says: the restart above
    // gave the workspace's terminal a new shell.
    let preview = match w.run(Body::PreviewArchive(pb::PreviewArchive { workspace_id: id.clone() })).await {
        Ok(Outcome::ArchivePreview(preview)) => preview,
        other => panic!("preview_archive: {other:?}"),
    };
    assert_eq!(preview.lost.len(), 1, "{preview:?}");
    assert!(preview.running_chats.is_empty(), "{preview:?}");
    let stops = match preview.live_terminals.len() {
        0 => String::new(),
        1 => " 1 terminal is closed.".to_string(),
        count => format!(" {count} terminals are closed."),
    };
    let archive_words = format!(
        "Archive demo / {name} (branch {branch}): its folder is removed, and its branch stays. Git does not hold these, and the archive keeps them: debug.log (4 bytes, ignored by git).{stops}"
    );
    let (asked, text, is_error) = w.asked("archive_workspace", archive.clone(), pb::ApprovalOption::Deny).await;
    check(&asked, "archive_workspace", "Archive a workspace", &archive_words);
    assert_eq!((text.as_str(), is_error), ("The owner denied this tool call.", true));
    assert_eq!(w.first().state(), pb::WorkspaceState::Ready, "a Deny changes nothing");
    assert!(w.w().folder(&id).join("debug.log").is_file());
    let (asked, text, is_error) = w.asked("archive_workspace", archive.clone(), pb::ApprovalOption::AllowOnce).await;
    check(&asked, "archive_workspace", "Archive a workspace", &archive_words);
    assert_eq!((text, is_error), (format!("Archived → demo / {name}."), false));
    assert_eq!(w.first().state(), pb::WorkspaceState::Archived);
    assert!(!w.w().folder(&id).exists(), "the folder is removed");
    // What git did not hold was kept, as the question said.
    let kept = w.w().top.join("root/state/archive").join(&id).join("files/debug.log");
    assert_eq!(std::fs::read_to_string(kept).expect("kept"), "boom");

    // Not one answer wrote a row, and every question was one of once or deny.
    assert_eq!(always_rows(), rows_before);
    let all = w.questions().await;
    assert!(all.iter().all(|asked| asked.options == once_or_deny), "{all:?}");
    assert_eq!(w.first().level, 0, "no level changed");
}

/// The four ask in the mode `ASK` too, and a question that nobody answers
/// before the turn ends runs nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_a_question_asks_in_the_mode_ask_and_ends_with_its_turn() {
    let w = World::asking().await;
    w.on_github();
    let workspace = w.first();
    let id = workspace.workspace_id.clone();
    commit_in(&w.w().folder(&id), "login.txt");
    w.c.c.ask_mode("claude").await;
    w.level(&id, Level::ChiefSteers).await;

    // With no turn open in the thread there is nobody to ask: nothing runs.
    let call =
        json!({"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "push_branch", "arguments": {"workspace": id}}});
    assert_eq!(w.hub(&w.thread, call).await, None, "the call ends with no reply");
    assert_eq!(w.at_origin(&workspace.branch), None);

    w.open_turn().await;
    let (asked, _, is_error) = w.asked("push_branch", json!({"workspace": id}), pb::ApprovalOption::Deny).await;
    assert_eq!(
        asked.options,
        [pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32],
        "Chief steers, the mode is ASK: asked all the same"
    );
    assert!(is_error);

    // The turn of the thread ends while a question waits: the call ends,
    // and a late Allow once changes nothing.
    let call =
        json!({"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "push_branch", "arguments": {"workspace": id}}});
    let ends = w.hub(&w.thread, call);
    let stops = async {
        let asked = w.question(&[asked.request_id.as_str()]).await;
        w.c.c.interrupt(&w.thread).await;
        asked
    };
    let (reply, waiting) = tokio::join!(ends, stops);
    assert_eq!(reply, None, "the call ended with its turn");
    let late = w.run(w.answer(&waiting.request_id, pb::ApprovalOption::AllowOnce, "")).await;
    assert!(matches!(late, Ok(Outcome::Done(_))), "{late:?}");
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(w.at_origin(&workspace.branch), None, "nothing was pushed");
    w.c.go();
}

// --------------------------------------------------- set_workspace_level

/// Section 3 rules 2 to 4: only the app changes a level; to "Chief drafts"
/// or "Chief steers" the workspace gets the newest thread when it has none,
/// and a thread is made when there is none; to "You steer" it keeps its
/// thread; Chief's own workspace is refused.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_set_workspace_level_is_the_owner_s_and_gives_the_newest_thread() {
    let mut world = World::bare().await;
    let first = world.first();
    let id = first.workspace_id.clone();
    let home = world.home.workspace_id.clone();
    assert!(world.stored(|s| s.chats_of(&home)).is_empty(), "no thread yet");

    // No thread: one is made, and the workspace follows it.
    let drafted = world.level(&id, Level::ChiefDrafts).await;
    let threads = world.stored(|s| s.chats_of(&home));
    assert_eq!(threads.len(), 1, "a thread was made");
    assert_eq!(
        (drafted.level(), drafted.chief_thread_id.as_str()),
        (Level::ChiefDrafts, threads[0].chat_id.as_str())
    );
    let stored = world.first();
    assert_eq!(
        (stored.level(), stored.chief_thread_id.as_str()),
        (Level::ChiefDrafts, threads[0].chat_id.as_str()),
        "stored as it was answered"
    );
    assert_eq!(world.shown_workspace(&id), drafted, "published as it was answered");
    world.thread = threads[0].chat_id.clone();
    let w = &world;

    // Where Chief drafts, a message is a draft. A turn runs in the chat.
    // (Before any level leaves "Chief steers": no wake takes the gate.)
    let chat = w.chat(&id, "Fix the login").await;
    let (_, draft) = w.act("send", json!({"chat": chat.chat_id, "text": "A draft."})).await;
    assert_eq!(draft.state(), State::Draft);
    w.c.gate();
    w.c.c.send(&chat.chat_id, "A long task.").await;
    w.c.gated().await;

    // A newer thread: a workspace with no thread gets it; one that has a thread keeps its own.
    tokio::time::sleep(Duration::from_millis(5)).await;
    let newer = w.c.claude_chat_in(&home).await.chat_id;
    let second = w.w().workspace(&first.project_id).await;
    let steered = w.level(&second.workspace_id, Level::ChiefSteers).await;
    assert_eq!(
        (steered.level(), steered.chief_thread_id.as_str()),
        (Level::ChiefSteers, newer.as_str())
    );
    let steered = w.level(&id, Level::ChiefSteers).await;
    assert_eq!(
        (steered.level(), steered.chief_thread_id.as_str()),
        (Level::ChiefSteers, w.thread.as_str())
    );
    assert_eq!(w.stored(|s| s.chats_of(&home)).len(), 2, "no thread was made when one is there");

    assert_eq!(w.action(&draft.action_id), draft, "a draft stays a draft where Chief steers now");

    // To "You steer": the thread stays, a draft stays, a turn that runs goes on.
    let taken_back = w.level(&id, Level::YouSteer).await;
    assert_eq!(
        (taken_back.level(), taken_back.chief_thread_id.as_str()),
        (Level::YouSteer, w.thread.as_str())
    );
    assert_eq!(w.shown_workspace(&id).level(), Level::YouSteer);
    assert_eq!(w.action(&draft.action_id), draft, "a draft stays");
    assert_eq!(
        w.c.c.listed(&chat.chat_id).state(),
        pb::SessionState::Running,
        "a turn that runs is not stopped"
    );
    assert!(
        !w.c.c
            .sent(&chat.chat_id)
            .iter()
            .any(|line| line["request"]["subtype"] == "interrupt")
    );
    w.c.go();
    // A level that is not set reads as "You steer".
    w.level(&id, Level::ChiefSteers).await;
    assert_eq!(w.level(&id, Level::Unspecified).await.level(), Level::YouSteer);

    // Chief's own workspace has no level to change.
    let set = |workspace_id: &str, level: i32| {
        Body::SetWorkspaceLevel(pb::SetWorkspaceLevel {
            workspace_id: workspace_id.to_string(),
            level,
        })
    };
    for level in [Level::YouSteer, Level::ChiefDrafts, Level::ChiefSteers] {
        let error = w.run(set(&home, level as i32)).await.expect_err("Chief's own");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, "This is Chief's own project."),
            "{level:?}"
        );
    }
    assert_eq!(w.stored(|s| s.workspace(&home)).expect("Chief's workspace").level, 0);
    // A level that the schema does not name, and a workspace that is not there.
    let error = w.run(set(&id, 4)).await.expect_err("no such level");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    let error = w.run(set(&new_id(), Level::ChiefSteers as i32)).await.expect_err("no workspace");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    assert_eq!(w.first().level(), Level::YouSteer, "nothing changed");
    // The command line never changes a level: an agent of a workspace can run it.
    let error = w.cli(set(&id, Level::ChiefSteers as i32)).await.expect_err("the command line");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, "Use the app.")
    );
    assert_eq!(w.first().level(), Level::YouSteer);
    // No tool of Chief changes a level either: where the owner steers, a message is a draft.
    let (_, still) = w.act("send", json!({"chat": chat.chat_id, "text": "Still a draft."})).await;
    assert_eq!(still.state(), State::Draft);
}

// --------------------------------------------------------------- save_idea

/// 5.2: `save_idea` saves an idea in Ideas, with its first line as its title.
#[tokio::test(flavor = "multi_thread")]
async fn e3003_save_idea_saves_an_idea_of_the_owner() {
    let w = World::new().await;
    assert_eq!(
        w.answered(
            "save_idea",
            json!({"text": "A dark mode for the phone.\nWith a switch in Settings."})
        )
        .await,
        "Saved to Ideas."
    );
    assert_eq!(
        w.answered("save_idea", json!({"text": "  Faster search  "})).await,
        "Saved to Ideas."
    );
    let ideas = match w.run(Body::ListIdeas(pb::ListIdeas {})).await {
        Ok(Outcome::Ideas(list)) => list.ideas,
        other => panic!("list_ideas: {other:?}"),
    };
    let mut saved: Vec<(String, String, String)> = ideas.into_iter().map(|idea| (idea.title, idea.body, idea.source)).collect();
    saved.sort();
    assert_eq!(
        saved,
        [
            (
                "A dark mode for the phone.".to_string(),
                "A dark mode for the phone.\nWith a switch in Settings.".to_string(),
                "typed".to_string()
            ),
            ("Faster search".to_string(), String::new(), "typed".to_string()),
        ]
    );
    assert_eq!(w.refused("save_idea", json!({})).await, "text is needed: a text.");
    assert_eq!(w.refused("save_idea", json!({"text": "  \n "})).await, "An idea needs words.");
    assert_eq!(
        w.refused("save_idea", json!({"text": "x".repeat(16_385)})).await,
        "text is at most 16384 bytes."
    );
}
