//! Part 17, wave 2 (CONTRACTS-17.md 7): where each workspace is, who it
//! waits on, what is left before merge, and the owner's test items from
//! `.context/review.json`. Card E1712.
//!
//! This file has the pure parts: `progress` (7.1 to 7.3), `test_items`
//! (7.4 rule 3) and `read_review` (7.4 rule 2), and the command
//! `answer_test_item` (7.4 rule 4). `progress_live.rs` computes and
//! publishes the progress of every workspace when one of its facts changes
//! (7.6).

use std::io::Read;
use std::path::Path;

use pitwall_core::EngineError;
use pitwall_core::limits::{REVIEW_FILE_MAX_BYTES, TEST_ITEMS_MAX, TEST_LATER_FOR, TEST_NOTE_MAX_BYTES, TEST_TEXT_MAX_BYTES};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::prompt_block::Block;
use pitwall_protocol::pb::{CheckState, LeftState, LeftWho, PullRequestState, SessionState, TestAnswer, WaitsOn, WorkspaceStage};
use pitwall_store::test_answers::TestAnswerRow;

use crate::engine::{Engine, now_ms};

// The file of the loop, beside this one (the card's `progress_live.rs`).
#[path = "progress_live.rs"]
mod live;

pub(crate) use live::{ProgressWatch, start};

/// The rows of "left before merge", in their order (7.2).
pub const AGENT_DONE: &str = "agent_done";
pub const COMMITTED: &str = "committed";
pub const QUESTIONS: &str = "questions";
pub const PR_OPEN: &str = "pr_open";
pub const CI: &str = "ci";
pub const PREVIEW: &str = "preview";
pub const TESTED: &str = "tested";
pub const REVIEWS: &str = "reviews";
pub const UP_TO_DATE: &str = "up_to_date";
pub const MERGE: &str = "merge";

/// The text of a row whose fact needs the first `GitState` (7.2).
pub const READING_GIT: &str = "Reading git…";

/// The file that the agent writes (7.4 rule 1), in the worktree.
pub const REVIEW_FILE: &str = ".context/review.json";

/// The facts of one workspace (7.1).
#[derive(Debug, Clone, Default)]
pub struct Facts {
    /// The workspace: its `error`, its `created_ms` and its ID.
    pub workspace: pb::Workspace,
    /// Its chats: `state`, `pending_approvals`, `active_ms`.
    pub chats: Vec<pb::Chat>,
    /// Its git state (CONTRACTS-17.md 8.3). `None` before the first.
    pub git: Option<pb::GitState>,
    /// The base branch of its project, for "Behind <base>".
    pub base: String,
    /// Its test items with the answers in force (`test_items`).
    pub tests: Vec<pb::TestItem>,
    pub now_ms: u64,
}

/// One row while it is made: the row, and its words for `next` (7.3).
struct Row {
    row: pb::LeftRow,
    next: String,
}

fn done(id: &str, url: &str) -> Row {
    Row {
        row: pb::LeftRow {
            id: id.to_string(),
            state: LeftState::Done as i32,
            who: LeftWho::Unspecified as i32,
            text: String::new(),
            url: url.to_string(),
        },
        next: String::new(),
    }
}

fn not_done(id: &str, who: LeftWho, text: String, next: String, url: &str) -> Row {
    Row {
        row: pb::LeftRow {
            id: id.to_string(),
            state: LeftState::NotDone as i32,
            who: who as i32,
            text,
            url: url.to_string(),
        },
        next,
    }
}

fn unknown(id: &str) -> Row {
    Row {
        row: pb::LeftRow {
            id: id.to_string(),
            state: LeftState::Unknown as i32,
            who: LeftWho::Unspecified as i32,
            text: READING_GIT.to_string(),
            url: String::new(),
        },
        next: String::new(),
    }
}

/// "1 check" or "2 checks".
fn count(n: usize, one: &str, many: &str) -> String {
    format!("{n} {}", if n == 1 { one } else { many })
}

/// A check of the preview deploy (row 6): its name starts with "Vercel" or
/// "Netlify", in any case.
fn is_preview(check: &pb::Check) -> bool {
    let name = check.name.to_lowercase();
    name.starts_with("vercel") || name.starts_with("netlify")
}

const WORKING: [SessionState; 4] = [
    SessionState::Starting,
    SessionState::Running,
    SessionState::RequiresAction,
    // Reserved, and never set today; the agent works while it compacts.
    SessionState::Compacting,
];

/// The progress of one workspace from its facts (7.1 to 7.3). Pure.
pub fn progress(facts: &Facts) -> pb::WorkspaceProgress {
    let states: Vec<SessionState> = facts.chats.iter().map(pb::Chat::state).collect();
    let any = |wanted: &[SessionState]| states.iter().any(|state| wanted.contains(state));
    let git = facts.git.as_ref();
    let pull = git.and_then(|git| git.pull_request.as_ref());
    let pull_state = pull.map(pb::PullRequest::state);
    let pull_url = pull.map_or("", |pull| pull.url.as_str());
    let open = matches!(pull_state, Some(PullRequestState::Open | PullRequestState::Draft));
    let origin = git.is_some_and(|git| !git.no_origin);
    let checks = pull.map_or(&[][..], |pull| pull.checks.as_slice());
    let mut rows = Vec::new();

    // 1. The agent is done.
    rows.push(if any(&WORKING) {
        not_done(
            AGENT_DONE,
            LeftWho::Agent,
            "An agent is working".into(),
            "the agent finishes".into(),
            "",
        )
    } else if any(&[SessionState::LimitWait]) {
        not_done(
            AGENT_DONE,
            LeftWho::Agent,
            "Waits at the usage limit".into(),
            "the agent finishes".into(),
            "",
        )
    } else {
        done(AGENT_DONE, "")
    });

    // 2. Committed and pushed. With no origin there is nowhere to push.
    rows.push(match git {
        None => unknown(COMMITTED),
        Some(git) => {
            let unpushed = if git.no_origin { 0 } else { git.unpushed };
            let mut parts = Vec::new();
            if git.uncommitted > 0 {
                parts.push(count(git.uncommitted as usize, "file not committed", "files not committed"));
            }
            if unpushed > 0 {
                parts.push(count(unpushed as usize, "commit not pushed", "commits not pushed"));
            }
            match parts.is_empty() {
                true => done(COMMITTED, ""),
                false => not_done(COMMITTED, LeftWho::Agent, parts.join(", "), "commit and push".into(), ""),
            }
        }
    });

    // 3. No approval waits.
    let approvals: usize = facts.chats.iter().map(|chat| chat.pending_approvals as usize).sum();
    rows.push(match approvals {
        0 => done(QUESTIONS, ""),
        1 => not_done(QUESTIONS, LeftWho::You, "1 approval waits".into(), "answer 1 approval".into(), ""),
        n => not_done(
            QUESTIONS,
            LeftWho::You,
            format!("{n} approvals wait"),
            format!("answer {n} approvals"),
            "",
        ),
    });

    // 4. The PR is open, and not a draft. A merged one was.
    if git.is_none() {
        rows.push(unknown(PR_OPEN));
    } else if origin {
        rows.push(match pull_state {
            Some(PullRequestState::Open | PullRequestState::Merged) => done(PR_OPEN, pull_url),
            Some(PullRequestState::Draft) => not_done(PR_OPEN, LeftWho::Agent, "Draft".into(), "open the PR".into(), pull_url),
            _ => not_done(PR_OPEN, LeftWho::Agent, "No PR yet".into(), "open the PR".into(), pull_url),
        });
    }

    // 5. CI: the checks other than the preview's.
    let ci: Vec<&pb::Check> = checks.iter().filter(|check| !is_preview(check)).collect();
    if git.is_none() {
        rows.push(unknown(CI));
    } else if !ci.is_empty() {
        let failed: Vec<&pb::Check> = ci.iter().copied().filter(|check| check.state() == CheckState::Failed).collect();
        let running = ci.iter().filter(|check| check.state() == CheckState::Pending).count();
        rows.push(if let Some(first) = failed.first() {
            let names: Vec<&str> = failed.iter().map(|check| check.name.as_str()).collect();
            let url = if first.url.is_empty() { pull_url } else { first.url.as_str() };
            not_done(
                CI,
                LeftWho::Agent,
                format!("{}: {}", count(failed.len(), "check fails", "checks fail"), names.join(", ")),
                format!("fix {}", count(failed.len(), "check", "checks")),
                url,
            )
        } else if running > 0 {
            not_done(
                CI,
                LeftWho::Github,
                count(running, "check runs", "checks run"),
                "checks run".into(),
                pull_url,
            )
        } else {
            done(CI, pull_url)
        });
    }

    // 6. The preview deploy, with its link.
    let previews: Vec<&pb::Check> = checks.iter().filter(|check| is_preview(check)).collect();
    let link = |check: Option<&&pb::Check>| match check {
        Some(check) if !check.url.is_empty() => check.url.clone(),
        _ => pull_url.to_string(),
    };
    if git.is_none() {
        rows.push(unknown(PREVIEW));
    } else if !previews.is_empty() {
        let with = |state: CheckState| previews.iter().find(|check| check.state() == state);
        rows.push(if let Some(failed) = with(CheckState::Failed) {
            not_done(
                PREVIEW,
                LeftWho::Agent,
                "The preview failed".into(),
                "fix the preview".into(),
                &link(Some(failed)),
            )
        } else if let Some(building) = with(CheckState::Pending) {
            not_done(
                PREVIEW,
                LeftWho::Github,
                "The preview builds".into(),
                "the preview builds".into(),
                &link(Some(building)),
            )
        } else {
            done(PREVIEW, &link(with(CheckState::Passed)))
        });
    }

    // 7. Tested by the owner.
    if !facts.tests.is_empty() {
        let left: Vec<&pb::TestItem> = facts.tests.iter().filter(|item| item.answer() != TestAnswer::Works).collect();
        let broken = left.iter().find(|item| item.answer() == TestAnswer::DoesNotWork);
        let first_open = left.iter().find(|item| item.answer() == TestAnswer::Open).or(left.first());
        rows.push(match (broken, first_open) {
            (Some(broken), _) => not_done(
                TESTED,
                LeftWho::Agent,
                format!("The agent fixes: {}", broken.title),
                format!("the agent fixes {}", broken.title),
                pull_url,
            ),
            (None, Some(first)) => not_done(
                TESTED,
                LeftWho::You,
                format!("{} of {} to test", left.len(), facts.tests.len()),
                format!("you test {}", first.title),
                pull_url,
            ),
            (None, None) => done(TESTED, pull_url),
        });
    }

    // 8. Reviews, when GitHub asks for one.
    let decision = pull.map_or("", |pull| pull.review_decision.as_str());
    if git.is_none() {
        rows.push(unknown(REVIEWS));
    } else if !decision.is_empty() {
        rows.push(match decision {
            "APPROVED" => done(REVIEWS, pull_url),
            "CHANGES_REQUESTED" => not_done(
                REVIEWS,
                LeftWho::Agent,
                "Changes asked".into(),
                "address the review".into(),
                pull_url,
            ),
            _ => not_done(REVIEWS, LeftWho::Github, "Waits for a review".into(), "a review".into(), pull_url),
        });
    }

    // 9. Up to date with the base.
    if git.is_none() {
        rows.push(unknown(UP_TO_DATE));
    } else if open && let Some(pull) = pull {
        let base = &facts.base;
        rows.push(if pull.conflicts {
            not_done(
                UP_TO_DATE,
                LeftWho::Agent,
                format!("Conflicts with {base}"),
                "resolve the conflicts".into(),
                pull_url,
            )
        } else if pull.merge_state == "BEHIND" {
            not_done(
                UP_TO_DATE,
                LeftWho::Agent,
                format!("Behind {base}"),
                format!("update from {base}"),
                pull_url,
            )
        } else {
            done(UP_TO_DATE, pull_url)
        });
    }

    // 10. The merge, by the owner.
    if git.is_none() {
        rows.push(unknown(MERGE));
    } else if origin {
        rows.push(match pull_state {
            Some(PullRequestState::Merged) => done(MERGE, pull_url),
            _ => not_done(MERGE, LeftWho::You, "Merge it".into(), "you merge".into(), pull_url),
        });
    }

    let is_done = |row: &Row| row.row.state == LeftState::Done as i32;
    let first_three_done = rows
        .iter()
        .filter(|row| [AGENT_DONE, COMMITTED, QUESTIONS].contains(&row.row.id.as_str()))
        .all(is_done);
    let before_merge_done = rows.iter().filter(|row| row.row.id != MERGE).all(is_done);
    let ahead = git.map(|git| git.ahead);
    let stage = match pull_state {
        Some(PullRequestState::Merged) => WorkspaceStage::Merged,
        Some(PullRequestState::Closed) => WorkspaceStage::Closed,
        _ if pull.is_none() && git.is_some_and(|git| git.ahead == 0 && git.uncommitted == 0) => WorkspaceStage::Idea,
        Some(PullRequestState::Open) if before_merge_done => WorkspaceStage::ReadyToMerge,
        _ if open => WorkspaceStage::InReview,
        _ if first_three_done && ahead.is_some_and(|ahead| ahead > 0) => WorkspaceStage::ReadyForPr,
        _ => WorkspaceStage::Building,
    };

    // The first row that is not done gives `next` and, after the chats, who
    // has the ball. A row that is not known has no words and no one.
    let first = rows.iter().find(|row| row.row.state == LeftState::NotDone as i32);
    let waits_on = if matches!(stage, WorkspaceStage::Merged | WorkspaceStage::Closed) {
        WaitsOn::Nobody
    } else if any(&[SessionState::RequiresAction]) || facts.workspace.error.is_some() {
        WaitsOn::You
    } else if any(&[SessionState::Starting, SessionState::Running, SessionState::Compacting]) {
        WaitsOn::Working
    } else if any(&[SessionState::LimitWait]) {
        WaitsOn::Stopped
    } else {
        match first.map(|row| row.row.who()) {
            Some(LeftWho::You) => WaitsOn::You,
            Some(LeftWho::Github) => WaitsOn::Github,
            _ => WaitsOn::Idle,
        }
    };
    let idle_since_ms = match waits_on {
        WaitsOn::Idle => facts
            .chats
            .iter()
            .map(|chat| chat.active_ms)
            .max()
            .unwrap_or(facts.workspace.created_ms),
        _ => 0,
    };
    pb::WorkspaceProgress {
        workspace_id: facts.workspace.workspace_id.clone(),
        stage: stage as i32,
        waits_on: waits_on as i32,
        next: first.map_or(String::new(), |row| format!("next: {}", row.next)),
        left: rows.into_iter().map(|row| row.row).collect(),
        tests: facts.tests.clone(),
        idle_since_ms,
        updated_ms: facts.now_ms,
    }
}

// --------------------------------------------------------- the test items

/// One item of `.context/review.json` as read (7.4 rule 2).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ReviewItem {
    pub id: String,
    pub title: String,
    /// A full http(s) address or a path that starts with "/", else empty.
    pub url: String,
    pub steps: Vec<String>,
    pub expect: String,
}

/// The review file as read: its items, and when it was written (ms since
/// the epoch; 0 with no file).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Review {
    pub items: Vec<ReviewItem>,
    pub modified_ms: u64,
}

/// The items with the answers in force (7.4 rule 3). An item with no row
/// is OPEN; DOES_NOT_WORK holds until the file is written after it; WORKS
/// while the item's `title` and `url` stay those it was given for; LATER
/// until `later_until_ms`. Pure.
pub fn test_items(review: &Review, answers: &[TestAnswerRow], now_ms: u64) -> Vec<pb::TestItem> {
    review
        .items
        .iter()
        .map(|item| {
            let mut test = pb::TestItem {
                id: item.id.clone(),
                title: item.title.clone(),
                url: item.url.clone(),
                steps: item.steps.clone(),
                expect: item.expect.clone(),
                answer: TestAnswer::Open as i32,
                ..Default::default()
            };
            let row = answers.iter().find(|row| row.item_id == item.id);
            let holds = row.is_some_and(|row| match row.answer {
                TestAnswer::Works => row.title == item.title && row.url == item.url,
                TestAnswer::DoesNotWork => review.modified_ms <= row.answered_ms,
                TestAnswer::Later => now_ms < row.later_until_ms,
                _ => false,
            });
            if let Some(row) = row.filter(|_| holds) {
                test.answer = row.answer as i32;
                test.note = row.note.clone();
                test.answered_ms = row.answered_ms;
                test.later_until_ms = row.later_until_ms;
            }
            test
        })
        .collect()
}

/// `text` cut to `max` bytes at a character boundary.
fn cut(text: &str, max: usize) -> String {
    if text.len() <= max {
        return text.to_string();
    }
    let mut end = max;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    text[..end].to_string()
}

#[derive(serde::Deserialize)]
struct FileShape {
    items: Vec<ItemShape>,
}

#[derive(serde::Deserialize)]
struct ItemShape {
    #[serde(default)]
    id: String,
    title: String,
    #[serde(default)]
    url: String,
    #[serde(default)]
    steps: Vec<String>,
    #[serde(default)]
    expect: String,
}

/// The milliseconds since the epoch of a modification time.
fn ms_of(time: std::io::Result<std::time::SystemTime>) -> u64 {
    time.ok()
        .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
        .map_or(0, |since| since.as_millis() as u64)
}

/// Reads `.context/review.json` of the worktree `folder` (7.4 rule 2). Not
/// async: it reads the disk. No `.context` or no file: no items, `Ok`. A
/// file that breaks a rule (a link, not a regular file, above
/// `REVIEW_FILE_MAX_BYTES`, not JSON, another shape): `Err` with why, and
/// the caller reads it as no items. Neither the folder `.context` nor the
/// file is followed through a link.
pub fn read_review(folder: &Path) -> Result<Review, String> {
    let context = folder.join(".context");
    match std::fs::symlink_metadata(&context) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => return Err(".context is not a folder".to_string()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Review::default()),
        Err(error) => return Err(format!(".context could not be looked at: {error}")),
    }
    let flags = rustix::fs::OFlags::RDONLY | rustix::fs::OFlags::NOFOLLOW | rustix::fs::OFlags::NONBLOCK | rustix::fs::OFlags::CLOEXEC;
    let fd = match rustix::fs::open(context.join("review.json"), flags, rustix::fs::Mode::empty()) {
        Ok(fd) => fd,
        Err(rustix::io::Errno::NOENT) => return Ok(Review::default()),
        Err(rustix::io::Errno::LOOP) => return Err("the file is a link".to_string()),
        Err(error) => return Err(format!("the file could not be opened: {}", std::io::Error::from(error))),
    };
    let file = std::fs::File::from(fd);
    let meta = file
        .metadata()
        .map_err(|error| format!("the file could not be looked at: {error}"))?;
    if !meta.is_file() {
        return Err("not a regular file".to_string());
    }
    if meta.len() > REVIEW_FILE_MAX_BYTES {
        return Err(format!("{} bytes, above {REVIEW_FILE_MAX_BYTES}", meta.len()));
    }
    let mut bytes = Vec::new();
    // The file can grow between the look and the read.
    file.take(REVIEW_FILE_MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| format!("the file could not be read: {error}"))?;
    if bytes.len() as u64 > REVIEW_FILE_MAX_BYTES {
        return Err(format!("above {REVIEW_FILE_MAX_BYTES} bytes"));
    }
    let shape: FileShape = serde_json::from_slice(&bytes).map_err(|error| format!("not the JSON of 7.4: {error}"))?;
    let items = shape
        .items
        .into_iter()
        .take(TEST_ITEMS_MAX)
        .enumerate()
        .map(|(index, item)| {
            let url = match ["http://", "https://", "/"].iter().any(|start| item.url.starts_with(start)) {
                true => cut(&item.url, TEST_TEXT_MAX_BYTES),
                false => String::new(),
            };
            ReviewItem {
                id: if item.id.is_empty() { index.to_string() } else { item.id },
                title: cut(&item.title, TEST_TEXT_MAX_BYTES),
                url,
                steps: item.steps.iter().map(|step| cut(step, TEST_TEXT_MAX_BYTES)).collect(),
                expect: cut(&item.expect, TEST_TEXT_MAX_BYTES),
            }
        })
        .collect();
    Ok(Review {
        items,
        modified_ms: ms_of(meta.modified()),
    })
}

/// The prompt of 7.4 rule 4 for an item that does not work.
pub fn fix_prompt(title: &str, note: &str) -> String {
    let saw = match note.is_empty() {
        true => String::new(),
        false => format!(": {note}"),
    };
    format!("The owner tested \"{title}\" and it does not work{saw}. Fix it, then write .context/review.json again.")
}

impl Engine {
    /// `answer_test_item` (CONTRACTS-17.md 7.4 rule 4): stores the owner's
    /// answer, publishes the workspace's progress, and with DOES_NOT_WORK
    /// sends the prompt of that rule to the chat that was active last. An
    /// unknown workspace or item is `NOT_FOUND`.
    pub(crate) async fn answer_test_item(&self, answer: &pb::AnswerTestItem) -> Result<(), EngineError> {
        let given = TestAnswer::try_from(answer.answer).unwrap_or(TestAnswer::Unspecified);
        if given == TestAnswer::Unspecified {
            return Err(EngineError::invalid("an answer is OPEN, WORKS, DOES_NOT_WORK or LATER"));
        }
        let workspace = self.workspace(&answer.workspace_id)?;
        self.not_archived(&workspace)?;
        let project = self.project(&workspace.project_id)?;
        // Only a git workspace has test items (`progress_live.rs`).
        let review = match project.kind {
            pb::ProjectKind::Git => self.review_of(&workspace.workspace_id).await,
            _ => Review::default(),
        };
        let item = review
            .items
            .into_iter()
            .find(|item| item.id == answer.item_id)
            .ok_or_else(|| EngineError::not_found(format!("no test item {}", answer.item_id)))?;
        let now = now_ms();
        let note = match given {
            TestAnswer::DoesNotWork => cut(&answer.note, TEST_NOTE_MAX_BYTES),
            _ => String::new(),
        };
        match given {
            TestAnswer::Open => self.store(|s| s.remove_test_answer(&workspace.workspace_id, &item.id))?,
            _ => {
                let row = TestAnswerRow {
                    workspace_id: workspace.workspace_id.clone(),
                    item_id: item.id.clone(),
                    answer: given,
                    note: note.clone(),
                    title: item.title.clone(),
                    url: item.url.clone(),
                    answered_ms: now,
                    later_until_ms: match given {
                        TestAnswer::Later => now.saturating_add(TEST_LATER_FOR.as_millis() as u64),
                        _ => 0,
                    },
                };
                self.store(|s| s.set_test_answer(&row))?;
            }
        }
        self.publish_progress_now(&workspace.workspace_id).await;
        if given == TestAnswer::DoesNotWork {
            self.ask_to_fix(&workspace.workspace_id, &fix_prompt(&item.title, &note)).await?;
        }
        Ok(())
    }

    /// Sends `prompt` to the owner's chat of the workspace that was active
    /// last, as `send_prompt` does (a checkpoint first, the queue while a
    /// turn runs), or to a new chat of the default agent when it has none.
    async fn ask_to_fix(&self, workspace_id: &str, prompt: &str) -> Result<(), EngineError> {
        let mut last: Option<pb::Chat> = None;
        self.registry().publish(|snapshot| {
            last = snapshot
                .chats
                .iter()
                .filter(|chat| chat.workspace_id == workspace_id && chat.parent_chat_id.is_empty())
                .max_by_key(|chat| chat.active_ms)
                .cloned();
            None
        });
        let chat_id = match last {
            Some(chat) => chat.chat_id,
            None => {
                let create = pb::CreateChat {
                    workspace_id: workspace_id.to_string(),
                    ..Default::default()
                };
                self.create_chat(create).await?.chat_id
            }
        };
        let send = pb::SendPrompt {
            chat_id,
            prompt_id: new_id(),
            blocks: vec![pb::PromptBlock {
                block: Some(Block::Text(prompt.to_string())),
            }],
        };
        self.send_prompt(send).await?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e1712_a_text_is_cut_at_a_character_boundary() {
        assert_eq!(cut("abc", 5), "abc");
        assert_eq!(cut("abcdef", 3), "abc");
        // "é" is two bytes: a cut in its middle goes before it.
        assert_eq!(cut("aé", 2), "a");
    }

    #[test]
    fn e1712_the_prompt_says_what_the_owner_saw() {
        assert_eq!(
            fix_prompt("Test the sign-up form", "The button does nothing"),
            "The owner tested \"Test the sign-up form\" and it does not work: The button does nothing. \
             Fix it, then write .context/review.json again."
        );
        assert_eq!(
            fix_prompt("Test the sign-up form", ""),
            "The owner tested \"Test the sign-up form\" and it does not work. Fix it, then write .context/review.json again."
        );
    }
}
