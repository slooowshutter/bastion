//! Test 15 (CONTRACTS-5.md 12.5, card E63): each recorded turn of each
//! agent is played through the whole engine with the replay agents (for
//! Codex with `--hub-ready` and `--only-hub`, 19.2), and the rows of
//! `usage_turn` are read: the five buckets of 12.5 exactly, and the sum of
//! the five equals the agent's own total. No real agent runs, no usage is
//! spent. `tests/chat/test15.sh` runs these tests by name.
//!
//! The decoders have the same numbers as unit tests (`e51_` and `e52_`);
//! what is new here is the road through the engine: the chat, the journal,
//! the fold and the store.

mod common;

use common::acp_world::AcpWorld;
use common::codex_world::{CodexWorld, approvals, items, turn_completed};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_store::UsageTurnRow;
use std::path::Path;
use std::time::{Duration, Instant};

use common::engine_world::PATIENCE;

const FLAGS: [&str; 2] = ["--hub-ready", "--only-hub"];
const LUNA: &str = "gpt-5.6-luna";
const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";

/// The five buckets of a row, in the order of 12.5: `input_new`,
/// `cache_read`, `cache_write`, `output`, `reasoning`.
fn buckets(row: &UsageTurnRow) -> [Option<u64>; 5] {
    [row.input_new, row.cache_read, row.cache_write, row.output, row.reasoning]
}

/// What 12.5 says of one turn: its five buckets and the total of the agent.
#[derive(Clone, Copy)]
struct Turn {
    buckets: [u64; 5],
    total: u64,
    status: &'static str,
}

const fn done(buckets: [u64; 5], total: u64) -> Turn {
    Turn {
        buckets,
        total,
        status: "completed",
    }
}

/// The rows of `usage_turn` of a chat, once there are `count` of them.
async fn rows(world: &common::engine_world::EngineWorld, chat_id: &str, count: usize) -> Vec<UsageTurnRow> {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let rows = world
            .store
            .lock()
            .expect("the store")
            .usage_turns_of(chat_id)
            .expect("the rows of usage_turn");
        if rows.len() >= count {
            // A short wait for a row that must not be there.
            tokio::time::sleep(Duration::from_millis(150)).await;
            return world
                .store
                .lock()
                .expect("the store")
                .usage_turns_of(chat_id)
                .expect("the rows of usage_turn");
        }
        assert!(Instant::now() < deadline, "never {count} rows, only {}", rows.len());
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

/// The rows of a chat have the numbers of 12.5, in the order of the turns.
fn check_codex(name: &str, found: &[UsageTurnRow], want: &[Turn]) {
    assert_eq!(found.len(), want.len(), "{name}: the rows of usage_turn: {found:?}");
    for (number, (row, turn)) in found.iter().zip(want).enumerate() {
        let at = format!("{name} row {}", number + 1);
        assert_eq!(buckets(row), turn.buckets.map(Some), "{at}");
        assert_eq!(
            turn.buckets.iter().sum::<u64>(),
            turn.total,
            "{at}: the sum of the five buckets is the total of the agent"
        );
        let sum: u64 = buckets(row).iter().map(|bucket| bucket.expect("a bucket")).sum();
        assert_eq!(sum, turn.total, "{at}: the sum of the row");
        assert_eq!(row.agent, "codex", "{at}");
        assert_eq!(row.model, LUNA, "{at}");
        assert_eq!(row.status, turn.status, "{at}");
        assert_eq!(row.account, "a", "{at}");
        assert!(row.cost_reported_usd.is_none(), "{at}: Codex reports no cost");
    }
}

/// Plays one Codex recording with the steps of its scenario and gives the
/// rows of `usage_turn`.
async fn codex_rows(name: &str, expected: usize) -> Vec<UsageTurnRow> {
    let mut c = CodexWorld::new(name, &FLAGS).await;
    let chat = c.chat().await;
    let id = chat.chat_id.as_str();
    // The scenario of each recording, as `e59_` plays it.
    match name {
        "text" | "profile-commit" => {
            c.send(id, "Go").await;
            c.turns(id, 1).await;
        }
        "command-approval" | "file-change" | "commit-in-worktree" | "hub" | "deny" => {
            c.send(id, "Go").await;
            let events = c.wait(id, "an approval", |events| !approvals(events).is_empty()).await;
            let decision = if name == "deny" {
                pb::ApprovalOption::Deny
            } else {
                pb::ApprovalOption::AllowOnce
            };
            c.answer(id, &approvals(&events)[0].request_id, decision).await;
            c.turns(id, 1).await;
        }
        "commit-in-worktree-unanswered" => {
            // Nobody answers the approval. The recorder closed stdin after
            // 158 s and the process ended with no `turn/completed`: here the
            // engine stops the process, which is the same note `exit`.
            c.send(id, "Go").await;
            c.wait(id, "an approval", |events| !approvals(events).is_empty()).await;
            c.stop_chat(id).await;
            c.turns(id, 1).await;
        }
        "interrupt" => {
            c.send(id, "Write an essay").await;
            c.wait(id, "the turn started", |events| {
                events.iter().any(|event| matches!(event.body, Some(EventBody::TurnStarted(_))))
            })
            .await;
            c.interrupt(id).await;
            let events = c.turns(id, 1).await;
            assert_eq!(
                events.iter().find_map(turn_completed).expect("the end").status(),
                pb::TurnStatus::Interrupted
            );
            c.send(id, "Reply with the single word pong").await;
            c.turns(id, 2).await;
        }
        "resume" | "hub-resume" => {
            c.send(id, "Go").await;
            c.turns(id, 1).await;
            c.w.restart(name == "hub-resume").await;
            c.send(id, "And now?").await;
            c.turns(id, 2).await;
        }
        other => panic!("no scenario for {other}"),
    }
    rows(&c.w, id, expected).await
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_text_sums_to_20430() {
    let found = codex_rows("text", 1).await;
    check_codex("text", &found, &[done([20_425, 0, 0, 5, 0], 20_430)]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_command_approval_sums_to_39642() {
    let found = codex_rows("command-approval", 1).await;
    check_codex("command-approval", &found, &[done([19_973, 19_584, 0, 85, 0], 39_642)]);
}

/// The example of 12.5: 18,084 / 17,536 / 0 / 97 / 77, sum 35,794.
#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_deny_sums_to_35794() {
    let found = codex_rows("deny", 1).await;
    check_codex("deny", &found, &[done([18_084, 17_536, 0, 97, 77], 35_794)]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_file_change_sums_to_39643() {
    let found = codex_rows("file-change", 1).await;
    check_codex("file-change", &found, &[done([7_161, 32_384, 0, 81, 17], 39_643)]);
}

/// The first turn has no frame and no row; the second sums to 20,526.
#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_interrupt_has_no_row_for_the_first_turn() {
    let found = codex_rows("interrupt", 1).await;
    check_codex("interrupt", &found, &[done([297, 20_224, 0, 5, 0], 20_526)]);
}

/// Both turns, on two processes: 20,435 and 20,463.
#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_resume_sums_to_20435_and_20463() {
    let found = codex_rows("resume", 2).await;
    check_codex(
        "resume",
        &found,
        &[done([20_430, 0, 0, 5, 0], 20_435), done([232, 20_224, 0, 7, 0], 20_463)],
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_commit_in_worktree_sums_to_104612() {
    let found = codex_rows("commit-in-worktree", 1).await;
    check_codex("commit-in-worktree", &found, &[done([21_895, 82_176, 0, 410, 131], 104_612)]);
}

/// The turn ends by the note `exit`: the sums so far, and the status
/// `failed` (6.3).
#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_commit_in_worktree_unanswered_sums_to_183013_and_fails() {
    let found = codex_rows("commit-in-worktree-unanswered", 1).await;
    check_codex(
        "commit-in-worktree-unanswered",
        &found,
        &[Turn {
            buckets: [28_687, 153_088, 0, 829, 409],
            total: 183_013,
            status: "failed",
        }],
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_profile_commit_sums_to_245179() {
    let found = codex_rows("profile-commit", 1).await;
    check_codex("profile-commit", &found, &[done([24_733, 219_264, 0, 999, 183], 245_179)]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_hub_sums_to_49912() {
    let found = codex_rows("hub", 1).await;
    check_codex("hub", &found, &[done([17_142, 32_640, 0, 107, 23], 49_912)]);
}

/// Two turns on two processes: 215,992 and 29,864.
#[tokio::test(flavor = "multi_thread")]
async fn e63_codex_hub_resume_sums_to_215992_and_29864() {
    let found = codex_rows("hub-resume", 2).await;
    check_codex(
        "hub-resume",
        &found,
        &[done([30_918, 184_320, 0, 313, 441], 215_992), done([288, 29_568, 0, 8, 0], 29_864)],
    );
}

// ------------------------------------------------------------ ACP

/// The prompts of process `process` of a recording, in order.
fn prompts(fixture: &str, process: u64) -> Vec<String> {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("../../tests/fixtures/opencode-acp/{fixture}.sent.jsonl"));
    std::fs::read_to_string(path)
        .expect("the recording")
        .lines()
        .map(|line| serde_json::from_str::<serde_json::Value>(line).expect("JSON"))
        .filter(|line| line["p"] == process)
        .map(|line| serde_json::from_str::<serde_json::Value>(line["line"].as_str().expect("line")).expect("JSON"))
        .filter(|line| line["method"] == "session/prompt")
        .map(|line| line["params"]["prompt"][0]["text"].as_str().expect("text").to_string())
        .collect()
}

/// The `ModelUsage` entries of the `usage_updated` events of a chat, one
/// for each turn that has one, in order.
fn usage_entries(events: &[pb::AgentEvent]) -> Vec<pb::ModelUsage> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::UsageUpdated(updated)) => Some(updated.turn.clone()),
            _ => None,
        })
        .flatten()
        .collect()
}

/// A row of an ACP turn with no tool call: the numbers of 12.5.
fn check_acp(name: &str, row: &UsageTurnRow, want: Turn) {
    assert_eq!(buckets(row), want.buckets.map(Some), "{name}");
    let sum: u64 = buckets(row).iter().map(|bucket| bucket.expect("a bucket")).sum();
    assert_eq!(sum, want.total, "{name}: the sum of the five buckets is totalTokens");
    assert_eq!((row.agent.as_str(), row.model.as_str()), ("opencode", DEEPSEEK), "{name}");
    assert_eq!(row.status, "completed", "{name}");
    assert_eq!(row.cost_reported_usd, Some(0.0), "{name}: USD, 0 in every recording");
}

/// A turn with a tool call: the five token columns are NULL, and the model
/// and the cost are there (12.1). The context size is not a column of the
/// row: it is the `context_window` of the entry of the `usage_updated`
/// event that made the row.
fn check_acp_tool_turn(name: &str, row: &UsageTurnRow, entry: &pb::ModelUsage) {
    assert_eq!(buckets(row), [None; 5], "{name}: not reported");
    assert_eq!((row.agent.as_str(), row.model.as_str()), ("opencode", DEEPSEEK), "{name}");
    assert_eq!(row.cost_reported_usd, Some(0.0), "{name}");
    assert_eq!(row.status, "completed", "{name}");
    assert_eq!(entry.context_window, Some(200_000), "{name}: the context size");
    assert_eq!(entry.cost_reported_usd, Some(0.0), "{name}");
    assert_eq!(buckets_of(entry), [None; 5], "{name}: the entry holds no bucket");
}

fn buckets_of(entry: &pb::ModelUsage) -> [Option<u64>; 5] {
    [entry.input_new, entry.cache_read, entry.cache_write, entry.output, entry.reasoning]
}

async fn acp_world(name: &str) -> (AcpWorld, pb::Chat) {
    let a = AcpWorld::new(name).await;
    let chat = a.chat_of("opencode", DEEPSEEK).await;
    (a, chat)
}

/// `text`: 15,112 / 1,792 / 0 / 4 / 0, sum 16,908.
#[tokio::test(flavor = "multi_thread")]
async fn e63_acp_text_sums_to_16908() {
    let (a, chat) = acp_world("text").await;
    a.c.send(&chat.chat_id, &prompts("text", 1)[0]).await;
    a.c.turns(&chat.chat_id, 1).await;
    let found = rows(&a.c.w, &chat.chat_id, 1).await;
    assert_eq!(found.len(), 1, "{found:?}");
    check_acp("text", &found[0], done([15_112, 1_792, 0, 4, 0], 16_908));
}

/// `cancel`: the cancelled turn has no row (its usage is all zeros: "not
/// reported"); the second turn sums to 17,124.
#[tokio::test(flavor = "multi_thread")]
async fn e63_acp_cancel_has_no_row_for_the_cancelled_turn() {
    let (a, chat) = acp_world("cancel").await;
    let texts = prompts("cancel", 1);
    a.c.send(&chat.chat_id, &texts[0]).await;
    a.c.wait_listed(&chat.chat_id, "RUNNING", |chat| chat.state() == pb::SessionState::Running)
        .await;
    a.c.interrupt(&chat.chat_id).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("the end").status(),
        pb::TurnStatus::Interrupted
    );
    a.c.send(&chat.chat_id, &texts[1]).await;
    a.c.turns(&chat.chat_id, 2).await;
    let found = rows(&a.c.w, &chat.chat_id, 1).await;
    assert_eq!(found.len(), 1, "no row for the cancelled turn: {found:?}");
    check_acp("cancel turn 2", &found[0], done([96, 17_024, 0, 4, 0], 17_124));
}

/// `load`, first turn: 16,906. The second turn (16,931) is on process 2 of
/// the recording, which holds `session/load`; the engine sends
/// `session/resume` to an agent that has it (7.5 rule 1), and the replay
/// agent waits for the line that the recorder sent. So that turn cannot be
/// played through the engine: `e52_the_usage_of_each_turn_with_no_tool_call_is_the_numbers_of_12_5`
/// holds it, and `test15.sh` names that test for it.
#[tokio::test(flavor = "multi_thread")]
async fn e63_acp_load_first_turn_sums_to_16906() {
    let (a, chat) = acp_world("load").await;
    a.c.send(&chat.chat_id, &prompts("load", 1)[0]).await;
    a.c.turns(&chat.chat_id, 1).await;
    let found = rows(&a.c.w, &chat.chat_id, 1).await;
    assert_eq!(found.len(), 1, "{found:?}");
    check_acp("load turn 1", &found[0], done([16_904, 0, 0, 2, 0], 16_906));
}

/// `hub-resume`: the first turn has a tool call (NULL buckets, the context
/// size and the cost); the second, after a restart, sums to 17,231.
#[tokio::test(flavor = "multi_thread")]
async fn e63_acp_hub_resume_first_turn_has_null_buckets_and_the_second_sums_to_17231() {
    let mut a = AcpWorld::new("hub-resume").await;
    let chat = a.chat_of("opencode", DEEPSEEK).await;
    let texts = (prompts("hub-resume", 1), prompts("hub-resume", 2));
    a.c.send(&chat.chat_id, &texts.0[0]).await;
    let events = a.c.turns(&chat.chat_id, 1).await;
    assert!(
        items(&events).iter().any(|item| item.kind() == pb::ItemKind::ToolCall),
        "the first turn has a tool call"
    );
    a.c.w.restart(true).await;
    a.c.send(&chat.chat_id, &texts.1[0]).await;
    a.c.turns(&chat.chat_id, 2).await;
    let found = rows(&a.c.w, &chat.chat_id, 2).await;
    assert_eq!(found.len(), 2, "{found:?}");
    let entries = usage_entries(&a.c.events(&chat.chat_id).await);
    check_acp_tool_turn("hub-resume turn 1", &found[0], &entries[0]);
    check_acp("hub-resume turn 2", &found[1], done([14_789, 2_432, 0, 10, 0], 17_231));
}

/// The three recordings with a tool call and an approval: a row whose five
/// token columns are NULL, with the cost and the context size.
async fn tool_turn(name: &str, decision: pb::ApprovalOption) {
    let (a, chat) = acp_world(name).await;
    a.c.send(&chat.chat_id, &prompts(name, 1)[0]).await;
    let events =
        a.c.wait(&chat.chat_id, "the approval", |events| !approvals(events).is_empty())
            .await;
    a.c.answer(&chat.chat_id, &approvals(&events)[0].request_id, decision).await;
    a.c.turns(&chat.chat_id, 1).await;
    let found = rows(&a.c.w, &chat.chat_id, 1).await;
    assert_eq!(found.len(), 1, "{name}: {found:?}");
    let entries = usage_entries(&a.c.events(&chat.chat_id).await);
    assert_eq!(entries.len(), 1, "{name}");
    check_acp_tool_turn(name, &found[0], &entries[0]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_acp_permission_allow_has_null_buckets() {
    tool_turn("permission-allow", pb::ApprovalOption::AllowOnce).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_acp_permission_deny_has_null_buckets() {
    tool_turn("permission-deny", pb::ApprovalOption::Deny).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e63_acp_permission_edit_has_null_buckets() {
    tool_turn("permission-edit", pb::ApprovalOption::AllowOnce).await;
}
