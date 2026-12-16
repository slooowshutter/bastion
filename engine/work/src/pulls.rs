//! Card E44. Pushes, pull requests and their checks (CONTRACTS-6.md
//! section 5): `push_branch`, `create_pull_request`, and the round that
//! reads the pull requests of a project for the `git:` stream.
//!
//! **Who calls.** The engine (`review.rs` and `git_stream.rs`, the lead)
//! finds the workspace, checks that it is `READY`, that its project is of
//! kind `GIT` with a GitHub origin (`github_repo`) and that its
//! organization has a GitHub login, and calls a function here with the
//! environment (the login and the git identity). It stores the result of
//! the two commands for their `command_id`, and it puts what `round` gives
//! into `GitState`. Nothing here reads the store.
//!
//! **Only `git` and `gh`.** Every call of GitHub is a run of `tools.gh`
//! with `--repo <owner>/<name>`, so a second remote never changes the
//! target. No HTTP here. A test puts a script in the place of `gh`.
//!
//! **Errors hold nothing that a tool printed** (CONTRACTS-6.md section 2):
//! what `git` and `gh` print can hold a path of the host or a remote with a
//! token. Every error here has one of the fixed texts below, exactly, and
//! what the tool printed goes to the log with `tracing::warn!`.
//!
//! `github_repo` is the lead's and is written: the `git:` stream needs it.
//! Every other function is a stub of card E44.
//!
//! Part 17 (CONTRACTS-17.md 8.2), card E1711: `round_with_reviews`, the
//! round of the `git:` loops, also reads the review of each watched branch.
//!
//! CONTRACTS-6.md 5.7 (5 Dec 2026), card E44d: `merge_pull_request`,
//! `read_pull_request` and `refresh_pull_request`.

use std::collections::{BTreeMap, HashMap};
use std::io::Write;
use std::path::Path;

use bastion_core::EngineError;
use bastion_core::limits::{
    CHECKS_MAX, GITHUB_TIME_MAX_BYTES, PR_BODY_MAX_BYTES, PR_COMMENT_MAX_BYTES, PR_COMMENTS_MAX, PR_LIST_MAX, PR_TITLE_MAX, PUSH_TIMEOUT,
    TOOL_TIMEOUT,
};
use bastion_core::text::shorten;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::{CheckState, ErrorCode, MergeMethod, PullRequestState};
use serde_json::Value;

use crate::git::Env;
use crate::tools::{ToolRun, Tools, run, run_to_vec};

pub(crate) mod checked_merge;
mod project_merges;

/// 5.2: origin has commits that the branch does not have. The code is
/// `FAILED_PRECONDITION`: the app offers "Push with force" by the code.
pub const ORIGIN_MOVED: &str = "origin has commits that this branch does not have";

/// 5.2: origin answered and said no. `TOOL_FAILED`.
pub const PUSH_REFUSED: &str = "origin refused the push";

/// 5.2: the push did not end in `PUSH_TIMEOUT`. `TOOL_FAILED`.
pub const PUSH_TOO_LONG: &str = "the push took too long";

/// 5.2: every other failure of a push. `TOOL_FAILED`.
pub const PUSH_FAILED: &str = "git could not push";

/// 5.3 rule 1. `FAILED_PRECONDITION`.
pub const NO_COMMIT: &str = "the branch has no commit to propose";

/// 5.4 rule 7: `gh` could not reach GitHub, or GitHub failed.
pub const NO_ANSWER: &str = "GitHub did not answer";

/// 5.4 rule 7: `gh` has no login that works.
pub const NOT_LOGGED_IN: &str = "the GitHub login of this organization is not logged in";

/// 5.4 rule 7: every other failure of `gh`, and an output of `gh` that
/// cannot be read.
pub const GH_FAILED: &str = "gh failed";

/// 5.7.1 rule 2: `list` found no open pull request of the branch.
/// `FAILED_PRECONDITION`, as every refusal of 5.7.1 but the last.
pub const NO_OPEN_PULL_REQUEST: &str = "this branch has no open pull request";

/// 5.7.1 rule 4.
pub const MERGE_DRAFT: &str = "a draft pull request cannot be merged";

/// 5.7.1 rule 4.
pub const MERGE_CONFLICTS: &str = "the pull request has conflicts with its base branch";

/// 5.7.1 rule 4.
pub const MERGE_CHECKS: &str = "a check of the pull request failed or still runs";

/// 5.7.1 rule 4: GitHub's merge state is none of `MERGEABLE_STATES`.
pub const MERGE_BLOCKED: &str = "GitHub does not allow this merge yet";

/// 5.7.1 rule 5: the head of the pull request is not the last commit of
/// the branch of the workspace.
pub const MERGE_NOT_PUSHED: &str = "the pull request does not end at the last commit of this branch";

/// 5.7.1 rule 5: `git rev-parse` did not start or did not end. `TOOL_FAILED`.
pub const BRANCH_UNREAD: &str = "git could not read the branch";

/// 5.7.1 rule 6: `gh pr merge` failed, and not for a login or the network.
/// `TOOL_FAILED`.
pub const MERGE_REFUSED: &str = "GitHub refused the merge";

/// The start of the name of the body file of `gh pr create`, in `tmp`. The
/// whole name is this plus a new UUID.
const BODY_PREFIX: &str = "bastion-pr-";

/// `TOOL_FAILED` with one of the fixed texts.
fn failed(text: &str) -> EngineError {
    EngineError::new(ErrorCode::ToolFailed, text)
}

/// `FAILED_PRECONDITION` with a fixed text.
fn refused(text: &str) -> EngineError {
    EngineError::new(ErrorCode::FailedPrecondition, text)
}

/// A run of `gh` that failed, as one of the three fixed texts (5.4 rule 7):
/// a run that did not end in time is `NO_ANSWER`, one that did not start or
/// whose output cannot be read is `GH_FAILED`. Pure.
fn gh_failure(error: &EngineError) -> EngineError {
    let text = if error.message.contains("did not end") {
        NO_ANSWER
    } else {
        GH_FAILED
    };
    failed(text)
}

/// The error of a run of `git push` that did not start or did not end
/// (5.2): a run that did not end in time is `PUSH_TOO_LONG`, every other
/// one is `PUSH_FAILED`. Pure.
fn push_failure(error: &EngineError) -> EngineError {
    let text = if error.message.contains("did not end") {
        PUSH_TOO_LONG
    } else {
        PUSH_FAILED
    };
    failed(text)
}

/// The status of a run of `gh` that is not 0, as one of the three fixed
/// texts, and the status of the answer. Pure.
fn gh_answer(outcome: Result<ToolRun, EngineError>) -> Result<ToolRun, EngineError> {
    match outcome {
        Ok(run) if run.success() => Ok(run),
        Ok(run) => Err(failed(gh_error(run.status, &run.stderr))),
        Err(error) => Err(gh_failure(&error)),
    }
}

/// One run of `gh` with `TOOL_TIMEOUT`, with the failure mapped. The
/// environment of `place` goes to it as it is.
async fn gh_run(tools: &Tools, args: &[&str], cwd: &Path, env: &Env) -> Result<ToolRun, EngineError> {
    gh_answer(run(&tools.gh, args, cwd, env, TOOL_TIMEOUT).await)
}

/// One run of `gh` whose whole stdout (`run_to_vec`: the answer can be
/// long) is the answer, as text. Pure of GitHub.
async fn gh_whole(tools: &Tools, args: &[&str], cwd: &Path, env: &Env) -> Result<String, EngineError> {
    let outcome = run_to_vec(&tools.gh, args, cwd, env, TOOL_TIMEOUT).await;
    let (run, printed) = match outcome {
        Ok((run, printed)) => (Ok(run), printed),
        Err(error) => (Err(error), Vec::new()),
    };
    gh_answer(run)?;
    String::from_utf8(printed).map_err(|error| {
        tracing::warn!(%error, "the output of gh is not UTF-8");
        failed(GH_FAILED)
    })
}

/// The origin rule of 5.1: `<owner>/<name>` of an origin that is a GitHub
/// repository, with its case kept, or `None`. Pure.
///
/// The three forms: `https://github.com/<owner>/<name>`,
/// `git@github.com:<owner>/<name>` and `ssh://git@github.com/<owner>/<name>`,
/// each with or without `.git` at the end, and with or without one `/`
/// after that. `<owner>` and `<name>` are not empty and hold only ASCII
/// letters, digits, `-`, `_` and `.`; `<owner>` starts with a letter or a
/// digit (so the value is never read as an option of `gh`); `<name>` is
/// not `.` or `..`. Anything else is `None`: another host, a path of this
/// host, an address with a user or a token, more or fewer than two parts.
pub fn github_repo(origin_url: &str) -> Option<String> {
    let rest = ["https://github.com/", "git@github.com:", "ssh://git@github.com/"]
        .iter()
        .find_map(|head| origin_url.strip_prefix(head))?;
    let rest = rest.strip_suffix('/').unwrap_or(rest);
    let rest = rest.strip_suffix(".git").unwrap_or(rest);
    let (owner, name) = rest.split_once('/')?;
    let fine = |part: &str| !part.is_empty() && part.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'));
    let starts_well = owner.chars().next().is_some_and(|c| c.is_ascii_alphanumeric());
    (fine(owner) && fine(name) && starts_well && name != "." && name != "..").then(|| format!("{owner}/{name}"))
}

/// Why origin did not take a push, read from what
/// `git push --porcelain` printed on its standard output.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PushRefusal {
    /// The branch moved at origin: `ORIGIN_MOVED`.
    Moved,
    /// Origin said no for another reason: `PUSH_REFUSED`.
    Refused,
    /// No line of a refused ref: `PUSH_FAILED`.
    Other,
}

/// Reads the porcelain output of a push that failed (5.2). Pure.
///
/// The line of a ref is `<flag>\t<from>:<to>\t<summary>`, with one tab
/// between its three fields. For a ref that origin did not take the flag
/// is `!`, for example (the real lines of git 2.54):
///
/// ```text
/// !\trefs/heads/feat:refs/heads/feat\t[rejected] (fetch first)
/// !\trefs/heads/feat:refs/heads/feat\t[rejected] (non-fast-forward)
/// !\trefs/heads/feat:refs/heads/feat\t[rejected] (stale info)
/// !\trefs/heads/feat:refs/heads/feat\t[rejected] (remote ref updated since checkout)
/// !\trefs/heads/feat:refs/heads/feat\t[remote rejected] (pre-receive hook declined)
/// ```
///
/// Only the lines that start with `!` and a tab count; the lines `To …`
/// and `Done`, and every other line, are skipped.
///
/// - `Moved`: a `!` line whose summary starts with `[rejected]` and holds
///   `non-fast-forward`, `fetch first`, `stale info` or `remote ref updated
///   since checkout` (the last one is `--force-if-includes` that stops a
///   force push: origin has a commit that this worktree fetched and never
///   had in its branch).
/// - `Refused`: there is a `!` line, and none of them is as above.
/// - `Other`: there is no `!` line.
pub fn push_refusal(porcelain: &str) -> PushRefusal {
    let moved = ["non-fast-forward", "fetch first", "stale info", "remote ref updated since checkout"];
    let mut saw_refused = false;
    for line in porcelain.lines() {
        let Some(rest) = line.strip_prefix("!\t") else {
            continue;
        };
        saw_refused = true;
        let summary = rest.split('\t').nth(1).unwrap_or("");
        if summary.starts_with("[rejected]") && moved.iter().any(|word| summary.contains(word)) {
            return PushRefusal::Moved;
        }
    }
    if saw_refused { PushRefusal::Refused } else { PushRefusal::Other }
}

/// The fixed text for a run of `gh` that ended with a status that is not
/// 0 (5.4 rule 7). Pure. `stderr` is compared in lower case. The first
/// rule that fits:
///
/// 1. `NOT_LOGGED_IN`: `status` is `Some(4)` (the status of `gh` for "log
///    in first"), or `stderr` holds `gh auth login`, `not logged in`,
///    `authentication` or `http 401`.
/// 2. `NO_ANSWER`: `stderr` holds `error connecting`, `could not resolve
///    host`, `connection refused`, `timeout`, `timed out` or `http 5` (a
///    status 500 to 599 of GitHub).
/// 3. `GH_FAILED`: everything else.
pub fn gh_error(status: Option<i32>, stderr: &str) -> &'static str {
    let said = stderr.to_ascii_lowercase();
    let has = |needle: &str| said.contains(needle);
    if status == Some(4) || has("gh auth login") || has("not logged in") || has("authentication") || has("http 401") {
        return NOT_LOGGED_IN;
    }
    if has("error connecting")
        || has("could not resolve host")
        || has("connection refused")
        || has("timeout")
        || has("timed out")
        || has("http 5")
    {
        return NO_ANSWER;
    }
    GH_FAILED
}

/// How many checks of a pull request passed, failed and still run,
/// counted before the cut at `CHECKS_MAX`. `SKIPPED` and `CANCELLED` are in
/// no count.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct CheckCounts {
    pub passed: u32,
    pub failed: u32,
    pub pending: u32,
}

/// A text field of a JSON object: a missing one, or one that is not a text,
/// is an empty text.
fn text_field(object: &serde_json::Map<String, Value>, key: &str) -> String {
    object.get(key).and_then(Value::as_str).unwrap_or("").to_string()
}

/// A URL of a JSON object: one that does not start with `https://` is
/// replaced by an empty text (5.4 rule 6).
fn safe_url(value: Option<&Value>) -> String {
    match value.and_then(Value::as_str) {
        Some(url) if url.starts_with("https://") => url.to_string(),
        _ => String::new(),
    }
}

/// The number of a pull request of a JSON value: a whole number of 1 to
/// `u32::MAX`, else `None`.
fn number_of(value: Option<&Value>) -> Option<u32> {
    let number = value?.as_u64()?;
    (1..=u64::from(u32::MAX)).contains(&number).then_some(number as u32)
}

/// The state of a pull request (5.4 rule 5). Words are compared with no
/// regard to case. A missing `state` is read as `OPEN`.
fn state_of(state: Option<&str>, is_draft: bool) -> i32 {
    let word = state.unwrap_or("OPEN").to_ascii_uppercase();
    match word.as_str() {
        "OPEN" if is_draft => PullRequestState::Draft as i32,
        "OPEN" => PullRequestState::Open as i32,
        "MERGED" => PullRequestState::Merged as i32,
        "CLOSED" => PullRequestState::Closed as i32,
        _ => PullRequestState::Unspecified as i32,
    }
}

/// The checks of a pull request, from the JSON that
/// `gh pr view <number> --json statusCheckRollup` prints (5.4 rules 2 to
/// 6). Pure. Use `serde_json::Value`.
///
/// `json` is an object. Its `statusCheckRollup` is a list of entries; when
/// it is missing or `null` the list is empty. A text that is not JSON, or
/// not an object, or a `statusCheckRollup` that is neither a list nor
/// `null`: `Err` with the code `TOOL_FAILED` and the message `GH_FAILED`.
///
/// **The kind of an entry**: its `__typename` is `CheckRun` or
/// `StatusContext`. With no `__typename` (the key is missing, or its value
/// is no text or an empty text), an entry that has the key `context` is a
/// `StatusContext`, any other a `CheckRun`. An entry with another
/// `__typename`, and an entry that is not an object, are skipped. A field
/// that is missing or not a text is read as an empty text.
///
/// ```json
/// {"statusCheckRollup":[
///  {"__typename":"CheckRun","name":"test","workflowName":"CI","status":"COMPLETED",
///   "conclusion":"SUCCESS","detailsUrl":"https://github.com/o/n/actions/runs/1/job/2",
///   "startedAt":"2026-11-12T10:00:00Z","completedAt":"2026-11-12T10:03:00Z"},
///  {"__typename":"StatusContext","context":"ci/circleci","state":"PENDING",
///   "targetUrl":"https://circleci.com/x","startedAt":"2026-11-12T10:00:05Z"}
/// ]}
/// ```
///
/// - **The name** (rule 3): for a `CheckRun`, `<workflowName> / <name>`
///   (a space at each side of the `/`) when `workflowName` is not empty,
///   else `name`. For a `StatusContext`, `context`.
/// - **Two entries with the same name**: the one with the newest
///   `startedAt` counts (the texts are compared as bytes: the form is
///   always `2026-11-12T10:00:00Z`; an empty one is the oldest). With the
///   same `startedAt`, the later one of the list.
/// - **The state** (rule 4), words compared with no regard to case. A
///   `CheckRun` whose `status` is not `COMPLETED` is `PENDING`. A completed
///   one by its `conclusion`: `SUCCESS` and `NEUTRAL` are `PASSED`,
///   `SKIPPED` is `SKIPPED`, `CANCELLED` is `CANCELLED`, and every other
///   one is `FAILED` (`FAILURE`, `TIMED_OUT`, `ACTION_REQUIRED`,
///   `STARTUP_FAILURE`, `STALE`, an empty one, a new word). A
///   `StatusContext` by its `state`: `SUCCESS` is `PASSED`, `PENDING` and
///   `EXPECTED` are `PENDING`, and every other one is `FAILED` (`FAILURE`,
///   `ERROR`, a new word).
/// - **The URL** (rule 6): `detailsUrl` of a `CheckRun`, `targetUrl` of a
///   `StatusContext`. One that does not start with `https://` is replaced
///   by an empty text.
/// - **The answer**: the checks sorted by the bytes of their names, cut to
///   the first `CHECKS_MAX`; and the counts of all of them, before the cut:
///   `PASSED` in `passed`, `FAILED` in `failed`, `PENDING` in `pending`.
pub fn checks_of(json: &str) -> Result<(Vec<pb::Check>, CheckCounts), EngineError> {
    let (checks, counts, _) = checks_with_timings(json)?;
    Ok((checks, counts))
}

fn checks_with_timings(json: &str) -> Result<(Vec<pb::Check>, CheckCounts, Vec<pb::CheckTiming>), EngineError> {
    let value: Value = serde_json::from_str(json).map_err(|_| failed(GH_FAILED))?;
    let object = value.as_object().ok_or_else(|| failed(GH_FAILED))?;
    let entries = match object.get("statusCheckRollup") {
        None | Some(Value::Null) => &[][..],
        Some(Value::Array(entries)) => entries.as_slice(),
        Some(_) => return Err(failed(GH_FAILED)),
    };
    // Keep each winning observation together and visit it in byte order.
    let mut by_name = BTreeMap::new();
    for entry in entries {
        let Some(entry) = entry.as_object() else {
            continue;
        };
        let kind = match entry.get("__typename").and_then(Value::as_str) {
            Some("CheckRun") => Kind::Run,
            Some("StatusContext") => Kind::Status,
            Some("") | None => {
                if entry.contains_key("context") {
                    Kind::Status
                } else {
                    Kind::Run
                }
            }
            Some(_) => continue,
        };
        let (name, state, url, timing) = match kind {
            Kind::Run => {
                let name = text_field(entry, "name");
                let workflow = text_field(entry, "workflowName");
                let name = if workflow.is_empty() {
                    name
                } else {
                    format!("{workflow} / {name}")
                };
                let status = text_field(entry, "status").to_ascii_uppercase();
                let state = if status != "COMPLETED" {
                    CheckState::Pending
                } else {
                    match text_field(entry, "conclusion").to_ascii_uppercase().as_str() {
                        "SUCCESS" | "NEUTRAL" => CheckState::Passed,
                        "SKIPPED" => CheckState::Skipped,
                        "CANCELLED" => CheckState::Cancelled,
                        _ => CheckState::Failed,
                    }
                };
                let timing = check_timing(entry, &status, state);
                (name, state, safe_url(entry.get("detailsUrl")), timing)
            }
            Kind::Status => {
                let name = text_field(entry, "context");
                let state = match text_field(entry, "state").to_ascii_uppercase().as_str() {
                    "SUCCESS" => CheckState::Passed,
                    "PENDING" | "EXPECTED" => CheckState::Pending,
                    _ => CheckState::Failed,
                };
                (name, state, safe_url(entry.get("targetUrl")), pb::CheckTiming::default())
            }
        };
        let started = entry.get("startedAt").and_then(Value::as_str).unwrap_or_default();
        if by_name.get(&name).is_none_or(|(old, _, _, _)| *old <= started) {
            by_name.insert(name, (started, state, url, timing));
        }
    }
    let mut counts = CheckCounts::default();
    let mut checks = Vec::new();
    let mut timings = Vec::new();
    for (name, (_, state, url, timing)) in by_name {
        match state {
            CheckState::Passed => counts.passed += 1,
            CheckState::Failed => counts.failed += 1,
            CheckState::Pending => counts.pending += 1,
            CheckState::Skipped | CheckState::Cancelled | CheckState::Unspecified => {}
        }
        if checks.len() < CHECKS_MAX {
            checks.push(pb::Check {
                name,
                state: state as i32,
                url,
            });
            timings.push(timing);
        }
    }
    if timings.iter().all(|timing| timing.started_at.is_empty()) {
        timings.clear();
    }
    Ok((checks, counts, timings))
}

fn check_timing(entry: &serde_json::Map<String, Value>, status: &str, state: CheckState) -> pb::CheckTiming {
    let completed_at = match state {
        CheckState::Pending if status == "IN_PROGRESS" => String::new(),
        CheckState::Passed | CheckState::Failed => {
            let end = check_time(entry, "completedAt");
            if end.is_empty() {
                return pb::CheckTiming::default();
            }
            end
        }
        _ => return pb::CheckTiming::default(),
    };
    let started_at = check_time(entry, "startedAt");
    if started_at.is_empty() {
        return pb::CheckTiming::default();
    }
    pb::CheckTiming { started_at, completed_at }
}

// Accept the bounded timestamp shape from GitHub. Calendar validity and clock skew belong to the client.
fn check_time(entry: &serde_json::Map<String, Value>, key: &str) -> String {
    let time = time_of(entry, key);
    let fits = |text: &str, pattern: &str| {
        text.len() == pattern.len()
            && text.bytes().zip(pattern.bytes()).all(|(byte, expected)| {
                if expected == b'0' {
                    byte.is_ascii_digit()
                } else {
                    byte == expected
                }
            })
    };
    let local = if let Some(local) = time.strip_suffix('Z') {
        local
    } else if let Some((local, offset)) = time.rsplit_once(['+', '-'])
        && fits(offset, "00:00")
    {
        local
    } else {
        return String::new();
    };
    let base = match local.split_once('.') {
        None => local,
        Some((base, rest)) if !rest.is_empty() && rest.bytes().all(|byte| byte.is_ascii_digit()) => base,
        Some(_) => return String::new(),
    };
    if fits(base, "0000-00-00T00:00:00") && !base.starts_with("0001") {
        time
    } else {
        String::new()
    }
}

/// The kind of an entry of `statusCheckRollup`.
#[derive(Clone, Copy)]
enum Kind {
    Run,
    Status,
}

/// The pull request of each branch, from the JSON list that `gh pr list
/// --json number,url,state,isDraft,headRefName,isCrossRepository,updatedAt`
/// prints (5.4 rules 1, 5 and 6). Pure. The key of the answer is the name
/// of the branch (`headRefName`).
///
/// ```json
/// [{"number":12,"url":"https://github.com/o/n/pull/12","state":"OPEN","isDraft":false,
///   "headRefName":"marc/caracas","isCrossRepository":false,"updatedAt":"2026-11-12T10:00:00Z"}]
/// ```
///
/// - A text that is not a JSON list: `Err` with the code `TOOL_FAILED` and
///   the message `GH_FAILED`. An entry that is not an object, or with no
///   `number` above 0, or with an empty `headRefName`, is skipped.
/// - An entry with `isCrossRepository` true is dropped: its head is in a
///   fork.
/// - **For each branch**: an entry whose `state` is `OPEN` (also a missing
///   one, see below) counts first.
///   With none, and among several open ones, the newest by `updatedAt`
///   (compared as bytes; with the same one, the higher `number`).
/// - **The state**: `OPEN` with `isDraft` true is `DRAFT`; `OPEN` is
///   `OPEN`; `MERGED` is `MERGED`; `CLOSED` is `CLOSED`; any other word is
///   `PULL_REQUEST_STATE_UNSPECIFIED`. Words are compared with no regard
///   to case. A list of `--state open` asked without `state` has none:
///   a missing `state` is read as `OPEN`. A `number` that is no whole
///   number of 1 to `u32::MAX` makes the entry one with no number.
/// - `url`: one that does not start with `https://` is replaced by an
///   empty text.
/// - `checks` is empty, the three counts are 0 and `existed` is false:
///   the caller fills them.
pub fn pull_requests_of(json: &str) -> Result<HashMap<String, pb::PullRequest>, EngineError> {
    let value: Value = serde_json::from_str(json).map_err(|_| failed(GH_FAILED))?;
    let list = value.as_array().ok_or_else(|| failed(GH_FAILED))?;
    // One entry per branch: open first, then the newest `updatedAt`, then
    // the higher `number`.
    let mut by_branch: HashMap<String, (bool, String, u32, pb::PullRequest)> = HashMap::new();
    for entry in list {
        let Some(object) = entry.as_object() else {
            continue;
        };
        let Some(number) = number_of(object.get("number")) else {
            continue;
        };
        let branch = text_field(object, "headRefName");
        if branch.is_empty() {
            continue;
        }
        if object.get("isCrossRepository").and_then(Value::as_bool).unwrap_or(false) {
            continue;
        }
        let state = object.get("state").and_then(Value::as_str);
        let is_draft = object.get("isDraft").and_then(Value::as_bool).unwrap_or(false);
        let raw_open = state.is_none_or(|word| word.eq_ignore_ascii_case("OPEN"));
        let updated = text_field(object, "updatedAt");
        let pull_request = pb::PullRequest {
            number,
            url: safe_url(object.get("url")),
            state: state_of(state, is_draft),
            ..Default::default()
        };
        let better = match by_branch.get(&branch) {
            None => true,
            Some((open, old_updated, old_number, _)) => {
                if raw_open != *open {
                    raw_open
                } else if updated != *old_updated {
                    updated.as_str() > old_updated.as_str()
                } else {
                    number > *old_number
                }
            }
        };
        if better {
            by_branch.insert(branch, (raw_open, updated, number, pull_request));
        }
    }
    Ok(by_branch
        .into_iter()
        .map(|(branch, (_, _, _, pull_request))| (branch, pull_request))
        .collect())
}

/// What the engine knows of a workspace for a push or a pull request.
#[derive(Debug, Clone, Copy)]
pub struct Place<'a> {
    pub tools: &'a Tools,
    /// The worktree of the workspace: `git` and `gh` run in it.
    pub worktree: &'a Path,
    /// The environment of the workspace: its login (`GH_CONFIG_DIR`) and
    /// its git identity (`GIT_CONFIG_GLOBAL`). It goes to every run, as it
    /// is: add no variable and remove none.
    pub env: &'a Env,
    /// `<owner>/<name>`, from `github_repo`: the value of every `--repo`.
    pub repo: &'a str,
    /// The branch of the workspace. Never empty: the caller refuses a
    /// workspace with no branch. It is what is pushed and what a pull
    /// request is of, also when `HEAD` of the worktree names another one.
    pub branch: &'a str,
    /// `settings.base_branch` of the project: the base of a new pull
    /// request.
    pub base_branch: &'a str,
    /// A folder that exists, for the body file and for outputs of `gh`. A
    /// file made there is removed before the function returns, in every
    /// case.
    pub tmp: &'a Path,
}

/// The open pull request of the branch of `place`, read fresh from GitHub
/// (5.3 rule 3), with its checks; or `None`.
///
/// 1. `gh pr list --repo <repo> --head <branch> --state open --json number,url,isDraft,isCrossRepository,headRefName`
///    in `place.worktree`, with `crate::tools::run` and `TOOL_TIMEOUT`.
/// 2. `pull_requests_of` of its output; the entry of `place.branch`. None:
///    `Ok(None)`.
/// 3. Else its checks: `gh pr view <number> --repo <repo> --json statusCheckRollup,mergeable`
///    read whole with `run_to_vec` (the output can be long), then
///    `checks_of`. They fill `checks`, `checks_passed`, `checks_failed` and
///    `checks_pending` of the pull request, and `conflicts_of` fills
///    `conflicts` (CONTRACTS-6.md 5.6).
///
/// **A run of `gh` that fails**, here and in every function below:
/// `TOOL_FAILED` with the message `gh_error(status, stderr)` when it ended
/// with a status that is not 0; `NO_ANSWER` when it did not end in time
/// (the message of the error of `run` holds `did not end`); `GH_FAILED`
/// when it did not start, and when its output cannot be read.
pub async fn open_pull_request(place: Place<'_>) -> Result<Option<pb::PullRequest>, EngineError> {
    let Some(mut pull_request) = open_listed(place).await? else {
        return Ok(None);
    };
    let number = pull_request.number.to_string();
    let json = gh_whole(
        place.tools,
        &["pr", "view", &number, "--repo", place.repo, "--json", "statusCheckRollup,mergeable"],
        place.worktree,
        place.env,
    )
    .await?;
    let (checks, counts) = checks_of(&json)?;
    pull_request.checks = checks;
    pull_request.checks_passed = counts.passed;
    pull_request.checks_failed = counts.failed;
    pull_request.checks_pending = counts.pending;
    pull_request.conflicts = conflicts_of(&json, pull_request.state);
    Ok(Some(pull_request))
}

/// Steps 1 and 2 of `open_pull_request`: the open pull request of the
/// branch, with no checks, or `None`.
async fn open_listed(place: Place<'_>) -> Result<Option<pb::PullRequest>, EngineError> {
    let list = gh_run(
        place.tools,
        &[
            "pr",
            "list",
            "--repo",
            place.repo,
            "--head",
            place.branch,
            "--state",
            "open",
            "--json",
            "number,url,isDraft,isCrossRepository,headRefName",
        ],
        place.worktree,
        place.env,
    )
    .await?;
    Ok(pull_requests_of(&list.stdout)?.remove(place.branch))
}

/// The push of 5.2, with no look at GitHub after it.
///
/// 1. In `place.worktree`, with `crate::tools::run` and `PUSH_TIMEOUT`:
///    `git push --porcelain -u origin <branch>:<branch>`. With `force`
///    true the arguments `--force-with-lease=<branch>` and
///    `--force-if-includes` come after `--porcelain`: the lease has no
///    value after the name of the branch. Never `--force`, and never
///    `--no-verify`: the hooks run.
/// 2. Status 0: `Ok`.
/// 3. A status that is not 0, by `push_refusal(stdout)`: `Moved` is
///    `FAILED_PRECONDITION` with `ORIGIN_MOVED`; `Refused` is `TOOL_FAILED`
///    with `PUSH_REFUSED`; `Other` is `TOOL_FAILED` with `PUSH_FAILED`.
/// 4. The run did not end in time (the message of the error of `run`
///    holds `did not end`): `TOOL_FAILED` with `PUSH_TOO_LONG`. Any other
///    error of `run`: `TOOL_FAILED` with `PUSH_FAILED`.
pub async fn push(place: Place<'_>, force: bool) -> Result<(), EngineError> {
    run_push(place, &push_args(place.branch, force)).await
}

/// Steps 1 to 4 of `push`, with the arguments of `git` given.
async fn run_push(place: Place<'_>, args: &[String]) -> Result<(), EngineError> {
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let outcome = run(&place.tools.git, &args, place.worktree, place.env, PUSH_TIMEOUT).await;
    match outcome {
        Ok(run) if run.success() => Ok(()),
        Ok(run) => Err(match push_refusal(&run.stdout) {
            PushRefusal::Moved => refused(ORIGIN_MOVED),
            PushRefusal::Refused => failed(PUSH_REFUSED),
            PushRefusal::Other => failed(PUSH_FAILED),
        }),
        Err(error) => Err(push_failure(&error)),
    }
}

/// The arguments of `git push` (5.2). Pure. With `force` true the lease and
/// `--force-if-includes` come after `--porcelain`, and the lease has no
/// value after the name of the branch. Never `--force`, never
/// `--no-verify`.
fn push_args(branch: &str, force: bool) -> Vec<String> {
    let mut args = vec!["push".to_string(), "--porcelain".to_string()];
    if force {
        args.push(format!("--force-with-lease={branch}"));
        args.push("--force-if-includes".to_string());
    }
    args.push("-u".to_string());
    args.push("origin".to_string());
    args.push(format!("{branch}:{branch}"));
    args
}

/// The arguments of the push of one commit to the branch (CONTRACTS-30.md
/// 5.2, card E3010). Pure. `<commit>:refs/heads/<branch>`: what is sent
/// is that commit, whatever the branch points at by then. No force, no
/// `-u` (a commit is no branch to follow), never `--no-verify`.
fn commit_push_args(commit: &str, branch: &str) -> Vec<String> {
    ["push", "--porcelain", "origin"]
        .iter()
        .map(|arg| arg.to_string())
        .chain([format!("{commit}:refs/heads/{branch}")])
        .collect()
}

/// The push of one commit (CONTRACTS-30.md 5.2, "What the yes is for"):
/// `commit` (a whole SHA) to the branch of `place` at origin, with no
/// force, then `open_pull_request(place)`, as `push_branch`. The errors
/// of `push`: origin's branch that has commits this one does not have is
/// `ORIGIN_MOVED`. For Chief's `push_branch`, after the owner's yes.
pub async fn push_commit(place: Place<'_>, commit: &str) -> Result<Option<pb::PullRequest>, EngineError> {
    run_push(place, &commit_push_args(commit, place.branch)).await?;
    match open_pull_request(place).await {
        Ok(found) => Ok(found),
        Err(error) => {
            tracing::warn!(%error, "the pull requests could not be read after a push");
            Ok(None)
        }
    }
}

/// `push_branch` (5.2): `push(place, force)`, whose error is returned, and
/// then `open_pull_request(place)`.
///
/// `Ok(Some(_))`: the push worked and the branch has an open pull request,
/// which is the answer. `Ok(None)`: the push worked and it has none (the
/// engine answers `done`). An error of `open_pull_request` is not the
/// error of the push: it goes to the log, and the answer is `Ok(None)`.
pub async fn push_branch(place: Place<'_>, force: bool) -> Result<Option<pb::PullRequest>, EngineError> {
    push(place, force).await?;
    match open_pull_request(place).await {
        Ok(found) => Ok(found),
        Err(error) => {
            tracing::warn!(%error, "the pull requests could not be read after a push");
            Ok(None)
        }
    }
}

/// `create_pull_request` (5.3). The answer is the pull request of the
/// branch, with its checks: a new one, or the open one that it had already
/// (`existed` true, and nothing was made).
///
/// 1. **The checks of the input**, each `INVALID_ARGUMENT`, before any run:
///    `title` has no character or more than `PR_TITLE_MAX` characters
///    (`chars().count()`), or holds a control character
///    (`char::is_control`); `body` has more than `PR_BODY_MAX_BYTES` bytes.
///    The message says which rule, in your words, and holds neither the
///    title nor the body.
/// 2. `git rev-list --count <base>..refs/heads/<branch>` in the worktree
///    (`run`, `TOOL_TIMEOUT`), the branch that `push_branch` sends and not
///    `HEAD` (decision 18): an agent can switch the worktree off the
///    branch. `<base>` is `origin/<base_branch>`, and the local
///    `<base_branch>` when origin has no such ref (the no-origin case of
///    5.3 rule 1). A count of 0, no base ref at all, and an output that is
///    no number: `FAILED_PRECONDITION` with `NO_COMMIT`. A run that did not
///    start or did not end: `TOOL_FAILED` with `PUSH_FAILED`.
/// 3. `push(place, false)`. Its error is returned as it is.
/// 4. `open_pull_request(place)`. `Some`: that one is the answer, with
///    `existed` true. Its error is returned.
/// 5. Else the body goes into a new file `<tmp>/<BODY_PREFIX><uuid>` of
///    mode 0600 (made with that mode: the body is private), and
///    `gh pr create --repo <repo> --base <base_branch> --head <branch> --title=<title> --body-file <file>`
///    runs (`run`, `TOOL_TIMEOUT`), with `--draft` as the last argument
///    when `draft` is true. The title is one argument with its flag
///    (`--title=…`), so a title that starts with `-` is no option. The
///    body file is removed after the run, in every case. A body file that
///    cannot be made or written: `TOOL_FAILED` with `GH_FAILED`.
/// 6. `gh pr create` prints the address of the new pull request as the
///    last line of its output that is not empty. That line, trimmed, must
///    start with `https://` and end with `/pull/<digits>`, and the digits
///    are the number, above 0. Anything else: `TOOL_FAILED` with
///    `GH_FAILED`.
/// 7. **The read back**: `gh pr view <number> --repo <repo> --json number,url,state,isDraft,statusCheckRollup,mergeable`
///    read whole with `run_to_vec`. The answer is built from that one
///    object: `number`, `url` and the state by the rules of
///    `pull_requests_of`, the checks and the counts by `checks_of`.
///    `existed` is false. When this read fails after the pull request was
///    made — a run of `gh` that fails, an output that cannot be read, or an
///    object with no `number` above 0 — the answer is `done` with no pull
///    request: `Ok` of an empty one (decision 19). The pull request exists
///    on GitHub all the same, and the next round of the `git:` stream shows
///    it; an error would make the owner make a second one.
pub async fn create_pull_request(place: Place<'_>, title: &str, body: &str, draft: bool) -> Result<pb::PullRequest, EngineError> {
    create(place, None, title, body, draft, |_| {}).await
}

/// `create_pull_request` of one commit (CONTRACTS-30.md 5.2, "What the yes
/// is for", card E3010): the count of step 2 is of `<base>..<commit>`, and
/// step 3 is the push of that commit (`push_commit`'s), not of the branch
/// as it is by then. For Chief's `open_pull_request`, after the owner's yes.
pub async fn create_pull_request_at(
    place: Place<'_>,
    commit: &str,
    title: &str,
    body: &str,
    draft: bool,
) -> Result<pb::PullRequest, EngineError> {
    create(place, Some(commit), title, body, draft, |_| {}).await
}

/// `create_pull_request`, of `commit` when one is given, else of the branch.
pub(crate) async fn create(
    place: Place<'_>,
    commit: Option<&str>,
    title: &str,
    body: &str,
    draft: bool,
    opened: impl FnOnce(u32),
) -> Result<pb::PullRequest, EngineError> {
    check_title(title)?;
    check_body(body)?;

    let tip = match commit {
        Some(commit) => commit.to_string(),
        None => format!("refs/heads/{}", place.branch),
    };
    if commit_count(place, &tip).await? == 0 {
        return Err(refused(NO_COMMIT));
    }

    match commit {
        Some(commit) => run_push(place, &commit_push_args(commit, place.branch)).await?,
        None => push(place, false).await?,
    }

    if let Some(found) = open_pull_request(place).await? {
        return Ok(pb::PullRequest { existed: true, ..found });
    }

    let body_file = place.tmp.join(format!("{BODY_PREFIX}{}", new_id()));
    if let Err(error) = crate::helpers::write_new(&body_file, 0o600, |file| file.write_all(body.as_bytes())) {
        tracing::warn!(%error, "the body of a pull request could not be written");
        return Err(failed(GH_FAILED));
    }

    let body_path = body_file.to_string_lossy().into_owned();
    let title_arg = format!("--title={title}");
    let mut args = vec![
        "pr".to_string(),
        "create".to_string(),
        "--repo".to_string(),
        place.repo.to_string(),
        "--base".to_string(),
        place.base_branch.to_string(),
        "--head".to_string(),
        place.branch.to_string(),
        title_arg,
        "--body-file".to_string(),
        body_path,
    ];
    if draft {
        args.push("--draft".to_string());
    }
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let outcome = run(&place.tools.gh, &args, place.worktree, place.env, TOOL_TIMEOUT).await;
    if let Err(error) = std::fs::remove_file(&body_file) {
        tracing::warn!(%error, "the body file of a pull request could not be removed");
    }
    let created = gh_answer(outcome)?;

    let Some(number) = number_from_create(&created.stdout) else {
        return Err(failed(GH_FAILED));
    };
    let number_text = number.to_string();
    let json = match gh_whole(
        place.tools,
        &[
            "pr",
            "view",
            &number_text,
            "--repo",
            place.repo,
            "--json",
            "number,url,state,isDraft,statusCheckRollup,mergeable",
        ],
        place.worktree,
        place.env,
    )
    .await
    {
        Ok(json) => json,
        Err(error) => {
            tracing::warn!(%error, "the new pull request could not be read back");
            return Ok(pb::PullRequest::default());
        }
    };
    match view_pull_request(&json) {
        Ok(pull_request) => {
            // Only the creation response and matching readback together prove a new request.
            if pull_request.number == number && !pull_request.existed {
                opened(number);
            }
            Ok(pull_request)
        }
        Err(error) => {
            tracing::warn!(%error, "the answer of the new pull request could not be read");
            Ok(pb::PullRequest::default())
        }
    }
}

/// The commits of `tip` (`refs/heads/<branch>`, or the commit of a yes)
/// that the base does not have (5.3 rule 1, decision 18). The range is
/// `<base>..<tip>`, where `<base>` is `origin/<base_branch>` and the local
/// `<base_branch>` when origin has no such ref. A count of 0, no base at
/// all, and an output that is no number are `FAILED_PRECONDITION` with
/// `NO_COMMIT`; a run that did not start or did not end is `TOOL_FAILED`
/// with `PUSH_FAILED`.
async fn commit_count(place: Place<'_>, tip: &str) -> Result<u64, EngineError> {
    let ranges = [
        format!("origin/{}..{tip}", place.base_branch),
        format!("{}..{tip}", place.base_branch),
    ];
    for range in &ranges {
        let outcome = run(
            &place.tools.git,
            &["rev-list", "--count", range],
            place.worktree,
            place.env,
            TOOL_TIMEOUT,
        )
        .await
        .map_err(|_| failed(PUSH_FAILED))?;
        if !outcome.success() {
            continue;
        }
        return outcome.stdout.trim().parse().map_err(|_| refused(NO_COMMIT));
    }
    Err(refused(NO_COMMIT))
}

/// The title rule of 5.3: 1 to `PR_TITLE_MAX` characters, no control
/// character. The message holds neither the title nor the body.
fn check_title(title: &str) -> Result<(), EngineError> {
    let count = title.chars().count();
    if count == 0 {
        return Err(EngineError::invalid("the title of a pull request is empty"));
    }
    if count > PR_TITLE_MAX {
        return Err(EngineError::invalid("the title of a pull request is too long"));
    }
    if title.chars().any(char::is_control) {
        return Err(EngineError::invalid("the title of a pull request holds a control character"));
    }
    Ok(())
}

/// The body rule of 5.3: at most `PR_BODY_MAX_BYTES` bytes.
fn check_body(body: &str) -> Result<(), EngineError> {
    if body.len() > PR_BODY_MAX_BYTES {
        return Err(EngineError::invalid("the body of a pull request is too long"));
    }
    Ok(())
}

/// The number of a pull request from what `gh pr create` printed: the last
/// line that is not empty, trimmed, that starts with `https://` and ends
/// with `/pull/<digits>`, above 0. Pure.
fn number_from_create(output: &str) -> Option<u32> {
    let last = output.lines().rev().find(|line| !line.trim().is_empty())?;
    let last = last.trim();
    let rest = last.strip_prefix("https://")?;
    let (_, digits) = rest.rsplit_once("/pull/")?;
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let number: u32 = digits.parse().ok()?;
    (number > 0).then_some(number)
}

/// Builds the answer of 5.3 step 7 from the object that
/// `gh pr view … --json number,url,state,isDraft,statusCheckRollup,mergeable`
/// prints. Pure.
fn view_pull_request(json: &str) -> Result<pb::PullRequest, EngineError> {
    let value: Value = serde_json::from_str(json).map_err(|_| failed(GH_FAILED))?;
    let object = value.as_object().ok_or_else(|| failed(GH_FAILED))?;
    let number = number_of(object.get("number")).ok_or_else(|| failed(GH_FAILED))?;
    let (checks, counts) = checks_of(json)?;
    let is_draft = object.get("isDraft").and_then(Value::as_bool).unwrap_or(false);
    let state = state_of(object.get("state").and_then(Value::as_str), is_draft);
    Ok(pb::PullRequest {
        existed: false,
        number,
        url: safe_url(object.get("url")),
        state,
        checks,
        checks_passed: counts.passed,
        checks_failed: counts.failed,
        checks_pending: counts.pending,
        conflicts: conflicts_of(json, state),
        // The read back asks for no review (its arguments are those of 5.3
        // step 7): the next round of the `git:` loops reads it
        // (`round_with_reviews`), and `Engine::pushed` keeps the last one.
        review_decision: String::new(),
        merge_state: String::new(),
    })
}

/// The words of `reviewDecision` that `PullRequest.review_decision` takes
/// (CONTRACTS-17.md 6.1).
const REVIEW_DECISIONS: [&str; 3] = ["APPROVED", "CHANGES_REQUESTED", "REVIEW_REQUIRED"];

/// The words of GitHub's `MergeStateStatus` that `PullRequest.merge_state`
/// takes (GitHub's GraphQL reference, enum `MergeStateStatus`).
const MERGE_STATES: [&str; 8] = ["BEHIND", "BLOCKED", "CLEAN", "DIRTY", "DRAFT", "HAS_HOOKS", "UNKNOWN", "UNSTABLE"];

/// CONTRACTS-17.md 8.2: `reviewDecision` and `mergeStateStatus` of the
/// object that `gh pr view` printed, as (`review_decision`, `merge_state`).
/// A word that GitHub does not list, no value (`gh` prints an empty text
/// for none), or an output that cannot be read: an empty text, so no other
/// text of GitHub reaches a client. Pure.
fn review_of(json: &str) -> (String, String) {
    let Ok(Value::Object(object)) = serde_json::from_str::<Value>(json) else {
        return (String::new(), String::new());
    };
    let word = |key: &str, known: &[&str]| {
        object
            .get(key)
            .and_then(Value::as_str)
            .filter(|word| known.contains(word))
            .unwrap_or("")
            .to_string()
    };
    (word("reviewDecision", &REVIEW_DECISIONS), word("mergeStateStatus", &MERGE_STATES))
}

/// CONTRACTS-6.md 5.6 rule 2: true when `mergeable` of the object that
/// `gh pr view` printed is `CONFLICTING` and the PR is open or a draft.
/// `UNKNOWN` (GitHub has not computed it yet), no value, or an output that
/// cannot be read: false, so a doubt never asks the agent for a merge of
/// the base. Pure.
fn conflicts_of(json: &str, state: i32) -> bool {
    let open = state == PullRequestState::Open as i32 || state == PullRequestState::Draft as i32;
    open && serde_json::from_str::<Value>(json)
        .ok()
        .and_then(|value| value.get("mergeable").and_then(Value::as_str).map(|word| word == "CONFLICTING"))
        .unwrap_or(false)
}

/// One round of 5.4 for one project: its pull requests, by branch.
///
/// `main` is the main folder of the project: `gh` runs in it, with `env`
/// (the environment of the project: its login). `branches` are the
/// branches of the workspaces that a client watches now. `_tmp` is not used
/// any more: no output goes through a file.
///
/// 1. **The list**: `gh pr list --repo <repo> --state all --limit <PR_LIST_MAX> --json number,url,state,isDraft,headRefName,isCrossRepository,updatedAt`,
///    read whole with `run_to_vec` and `TOOL_TIMEOUT`. `pull_requests_of` of
///    it gives the answer.
/// 2. **The checks**, for each branch of `branches` that has a pull request
///    in the answer, one after the other:
///    `gh pr view <number> --repo <repo> --json statusCheckRollup,mergeable`, with
///    `run_to_vec` too, then `checks_of`. They fill `checks`,
///    `checks_passed`, `checks_failed` and `checks_pending` of that pull
///    request. The pull request of a branch that is not in `branches`
///    stays with no checks.
///
/// The first run that fails ends the round with its error (the rule of
/// `open_pull_request`): the caller keeps the old state and shows the
/// message as `pr_error`.
pub async fn round(
    tools: &Tools,
    main: &Path,
    env: &Env,
    repo: &str,
    branches: &[String],
    _tmp: &Path,
) -> Result<HashMap<String, pb::PullRequest>, EngineError> {
    let mut by_branch = listed(tools, main, env, repo).await?;
    for branch in branches {
        let Some(pull_request) = by_branch.get_mut(branch) else {
            continue;
        };
        let json = viewed(tools, main, env, repo, pull_request.number, ROUND_VIEW).await?;
        fill(pull_request, &json)?;
    }
    Ok(by_branch)
}

/// What `round` asks of each watched branch (5.4 rule 2).
const ROUND_VIEW: &str = "statusCheckRollup,mergeable";

/// What the round of the `git:` loops asks of each watched branch: also its
/// review (CONTRACTS-17.md 8.2), in the same run of `gh`, so a round costs
/// no run more for it.
const REVIEW_VIEW: &str = "statusCheckRollup,mergeable,reviewDecision,mergeStateStatus";

#[cfg(test)]
pub(crate) async fn round_with_reviews(
    tools: &Tools,
    main: &Path,
    env: &Env,
    repo: &str,
    branches: &[String],
    known: &HashMap<String, pb::PullRequest>,
    _tmp: &Path,
) -> Result<HashMap<String, pb::PullRequest>, EngineError> {
    round_with_timings(tools, main, env, repo, branches, known, &mut HashMap::new()).await
}

/// Part 17 (CONTRACTS-17.md 8.2), card E1711: the round of the `git:`
/// loops of the engine. `round` stays as CONTRACTS-6.md 5.4 says it, word
/// for word, as its acceptance test holds. Here, in the same steps:
///
/// - The view of a branch also asks for `reviewDecision` and
///   `mergeStateStatus`, which fill `review_decision` and `merge_state`
///   (`review_of`).
/// - Only an open pull request (or a draft, or one of a state that has no
///   name) is viewed at each round. A merged or closed one keeps the view
///   that `known` (the answer of the last round) has of it, the same number
///   in the same state; with none it is viewed once. Every watched
///   workspace has its branch here, and the open pull requests are few:
///   the rounds cost GitHub little.
/// - The answer holds only the branches of `branches`, each one viewed: a
///   pull request whose checks were never read is left out rather than
///   shown with no check.
pub(crate) async fn round_with_timings(
    tools: &Tools,
    main: &Path,
    env: &Env,
    repo: &str,
    branches: &[String],
    known: &HashMap<String, pb::PullRequest>,
    timings: &mut HashMap<String, Vec<pb::CheckTiming>>,
) -> Result<HashMap<String, pb::PullRequest>, EngineError> {
    let listed = listed(tools, main, env, repo).await?;
    let mut by_branch = HashMap::new();
    for branch in branches {
        let Some(mut pull_request) = listed.get(branch).cloned() else {
            continue;
        };
        if by_branch.contains_key(branch) {
            continue;
        }
        let finished = [PullRequestState::Merged as i32, PullRequestState::Closed as i32].contains(&pull_request.state);
        match known.get(branch) {
            Some(old) if finished && old.number == pull_request.number && old.state == pull_request.state => {
                pull_request = pb::PullRequest {
                    existed: false,
                    url: pull_request.url,
                    ..old.clone()
                };
            }
            _ => {
                let json = viewed(tools, main, env, repo, pull_request.number, REVIEW_VIEW).await?;
                timings.insert(branch.clone(), fill(&mut pull_request, &json)?);
            }
        }
        by_branch.insert(branch.clone(), pull_request);
    }
    timings.retain(|branch, times| !times.is_empty() && by_branch.contains_key(branch));
    Ok(by_branch)
}

/// Step 1 of `round`: the pull requests of the project, by branch, with no
/// checks.
async fn listed(tools: &Tools, main: &Path, env: &Env, repo: &str) -> Result<HashMap<String, pb::PullRequest>, EngineError> {
    listed_of(tools, main, env, repo, &[]).await
}

/// `gh pr list --repo <repo> [more] --state all --limit <PR_LIST_MAX> --json …`,
/// read by `pull_requests_of`.
async fn listed_of(
    tools: &Tools,
    cwd: &Path,
    env: &Env,
    repo: &str,
    more: &[&str],
) -> Result<HashMap<String, pb::PullRequest>, EngineError> {
    let limit = PR_LIST_MAX.to_string();
    let mut args = vec!["pr", "list", "--repo", repo];
    args.extend_from_slice(more);
    args.extend_from_slice(&[
        "--state",
        "all",
        "--limit",
        &limit,
        "--json",
        "number,url,state,isDraft,headRefName,isCrossRepository,updatedAt",
    ]);
    let json = gh_whole(tools, &args, cwd, env).await?;
    pull_requests_of(&json)
}

/// `gh pr view <number> --repo <repo> --json <fields>`: what it printed.
async fn viewed(tools: &Tools, main: &Path, env: &Env, repo: &str, number: u32, fields: &str) -> Result<String, EngineError> {
    let number = number.to_string();
    gh_whole(tools, &["pr", "view", &number, "--repo", repo, "--json", fields], main, env).await
}

/// Step 2 of `round`: the checks, `conflicts` and the review of a pull
/// request, from what its view printed.
fn fill(pull_request: &mut pb::PullRequest, json: &str) -> Result<Vec<pb::CheckTiming>, EngineError> {
    let (checks, counts, timings) = checks_with_timings(json)?;
    pull_request.checks = checks;
    pull_request.checks_passed = counts.passed;
    pull_request.checks_failed = counts.failed;
    pull_request.checks_pending = counts.pending;
    pull_request.conflicts = conflicts_of(json, pull_request.state);
    (pull_request.review_decision, pull_request.merge_state) = review_of(json);
    Ok(timings)
}

// ------------------------------------------- merge and details (5.7)

/// What a merge reads of the pull request before it (5.7.1 rule 3).
const MERGE_VIEW: &str = "statusCheckRollup,mergeable,reviewDecision,mergeStateStatus,headRefOid";

/// The read back after a merge (5.7.1 rule 7).
const MERGED_VIEW: &str = "number,url,state,isDraft,statusCheckRollup,mergeable,reviewDecision,mergeStateStatus";

/// What `read_pull_request` reads (5.7.2 rule 2).
const DETAILS_VIEW: &str = "title,body,comments,reviews,statusCheckRollup,mergeable,reviewDecision,mergeStateStatus";

/// The merge states of GitHub that a merge goes on with (5.7.1 rule 4).
/// `UNSTABLE` is a check that is not required and did not pass: rule 4
/// already refused a failed or running one.
const MERGEABLE_STATES: [&str; 3] = ["CLEAN", "HAS_HOOKS", "UNSTABLE"];

/// The words of a review's `state` that `PullRequestReview.state` takes.
const REVIEW_STATES: [&str; 5] = ["APPROVED", "CHANGES_REQUESTED", "COMMENTED", "DISMISSED", "PENDING"];

/// The flag of `gh pr merge` for a `MergeMethod`, or `None` for none.
pub(crate) fn merge_flag(method: i32) -> Option<&'static str> {
    match MergeMethod::try_from(method).ok()? {
        MergeMethod::Merge => Some("--merge"),
        MergeMethod::Squash => Some("--squash"),
        MergeMethod::Rebase => Some("--rebase"),
        MergeMethod::Unspecified => None,
    }
}

/// Why this open pull request is not merged now (5.7.1 rule 4), as its
/// fixed text, or `None`. Pure.
fn merge_refusal(pull_request: &pb::PullRequest) -> Option<&'static str> {
    if pull_request.state == PullRequestState::Draft as i32 {
        Some(MERGE_DRAFT)
    } else if pull_request.conflicts || pull_request.merge_state == "DIRTY" {
        Some(MERGE_CONFLICTS)
    } else if pull_request.checks_failed > 0 || pull_request.checks_pending > 0 {
        Some(MERGE_CHECKS)
    } else if !MERGEABLE_STATES.contains(&pull_request.merge_state.as_str()) {
        Some(MERGE_BLOCKED)
    } else {
        None
    }
}

/// `headRefOid` of what `gh pr view` printed: 40 or 64 lower-case hex
/// characters, else `None`. Pure.
fn head_of(json: &str) -> Option<String> {
    let value: Value = serde_json::from_str(json).ok()?;
    let head = value.get("headRefOid")?.as_str()?;
    valid_head(head).then(|| head.to_string())
}

pub(crate) fn valid_head(head: &str) -> bool {
    let hex = head.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b));
    hex && matches!(head.len(), 40 | 64)
}

/// The last commit of `refs/heads/<branch>` in the worktree (5.7.1 rule 5).
async fn branch_head(place: Place<'_>) -> Result<String, EngineError> {
    let reference = format!("refs/heads/{}", place.branch);
    match run(
        &place.tools.git,
        &["rev-parse", "--verify", "--quiet", &reference],
        place.worktree,
        place.env,
        TOOL_TIMEOUT,
    )
    .await
    {
        Ok(found) if found.success() => Ok(found.stdout.trim().to_string()),
        // No such branch here: the pull request cannot end at it.
        Ok(_) => Err(refused(MERGE_NOT_PUSHED)),
        Err(error) => {
            tracing::warn!(%error, "the branch of a merge could not be read");
            Err(failed(BRANCH_UNREAD))
        }
    }
}

/// Both merge commands pin the exact number and commit on GitHub.
async fn merge_at(place: Place<'_>, number: u32, flag: &str, head: &str) -> Result<(), EngineError> {
    let number = number.to_string();
    let match_head = format!("--match-head-commit={head}");
    let args = ["pr", "merge", &number, "--repo", place.repo, flag, &match_head];
    match run(&place.tools.gh, &args, place.worktree, place.env, TOOL_TIMEOUT).await {
        Ok(merged) if merged.success() => {}
        Ok(merged) => {
            tracing::warn!(status = ?merged.status, "gh pr merge failed");
            let text = gh_error(merged.status, &merged.stderr);
            return Err(failed(if text == GH_FAILED { MERGE_REFUSED } else { text }));
        }
        Err(error) => return Err(gh_failure(&error)),
    }
    Ok(())
}

/// `merge_pull_request` (5.7.1): GitHub merges the open pull request of the
/// branch of `place` with `method`. The answer is the pull request, read
/// back after the merge.
///
/// 1. `method` must be one of the three, else `INVALID_ARGUMENT`, before
///    any run.
/// 2. `open_listed`: none is `FAILED_PRECONDITION` `NO_OPEN_PULL_REQUEST`.
/// 3. `gh pr view <number> --repo <repo> --json MERGE_VIEW` fills its
///    checks, `conflicts`, review and merge state (`fill`).
/// 4. `merge_refusal`: a draft, conflicts, a check that failed or runs, a
///    merge state that is not in `MERGEABLE_STATES`.
/// 5. `headRefOid` must be the last commit of `refs/heads/<branch>`, so
///    what GitHub merges is what the workspace holds: no commit that is not
///    pushed is left behind, and none that the owner never saw goes in.
/// 6. `gh pr merge <number> --repo <repo> --<method> --match-head-commit=<oid>`:
///    GitHub refuses too if the head moved after step 3. Never `--admin`
///    (it would pass over the rules of the branch), never `--auto`, never
///    `--delete-branch` (the worktree stands on the branch). A status that
///    is not 0 is `gh_error`, with `MERGE_REFUSED` in the place of
///    `GH_FAILED`; what `gh` printed goes to the log only.
/// 7. The read back of `MERGED_VIEW`, as `create_pull_request` step 7 (a
///    merge queue can leave it open). When it fails, the pull request of
///    step 3, merged: the merge happened.
pub async fn merge_pull_request(place: Place<'_>, method: i32) -> Result<pb::PullRequest, EngineError> {
    let flag = merge_flag(method).ok_or_else(|| EngineError::invalid("the merge method is missing"))?;
    let Some(mut pull_request) = open_listed(place).await? else {
        return Err(refused(NO_OPEN_PULL_REQUEST));
    };
    let json = viewed(place.tools, place.worktree, place.env, place.repo, pull_request.number, MERGE_VIEW).await?;
    fill(&mut pull_request, &json)?;
    if let Some(text) = merge_refusal(&pull_request) {
        return Err(refused(text));
    }
    let head = head_of(&json).ok_or_else(|| failed(GH_FAILED))?;
    if branch_head(place).await? != head {
        return Err(refused(MERGE_NOT_PUSHED));
    }

    merge_at(place, pull_request.number, flag, &head).await?;

    let read_back = viewed(place.tools, place.worktree, place.env, place.repo, pull_request.number, MERGED_VIEW)
        .await
        .and_then(|json| {
            let mut read = view_pull_request(&json)?;
            (read.review_decision, read.merge_state) = review_of(&json);
            Ok(read)
        });
    match read_back {
        Ok(read) => Ok(read),
        Err(error) => {
            tracing::warn!(%error, "the merged pull request could not be read back");
            Ok(pb::PullRequest {
                state: PullRequestState::Merged as i32,
                conflicts: false,
                merge_state: String::new(),
                ..pull_request
            })
        }
    }
}

/// The pull request of the branch of `place` (5.7.2 rule 1): of the whole
/// list of its head, the one that `pull_requests_of` picks (the open one,
/// else the newest), with no checks; or `None`.
async fn branch_listed(place: Place<'_>) -> Result<Option<pb::PullRequest>, EngineError> {
    let more = ["--head", place.branch];
    Ok(listed_of(place.tools, place.worktree, place.env, place.repo, &more)
        .await?
        .remove(place.branch))
}

/// `refresh_pull_request` (5.7.3): the pull request of the branch of
/// `place`, read now as a round of the `git:` loops reads it
/// (`branch_listed`, then the view of `REVIEW_VIEW`); `None` when the
/// branch has none.
pub async fn refresh_pull_request(place: Place<'_>) -> Result<Option<pb::PullRequest>, EngineError> {
    Ok(refresh_with_timings(place).await?.0)
}

pub(crate) async fn refresh_with_timings(place: Place<'_>) -> Result<(Option<pb::PullRequest>, Vec<pb::CheckTiming>), EngineError> {
    let Some(mut pull_request) = branch_listed(place).await? else {
        return Ok((None, Vec::new()));
    };
    let json = viewed(place.tools, place.worktree, place.env, place.repo, pull_request.number, REVIEW_VIEW).await?;
    let timings = fill(&mut pull_request, &json)?;
    Ok((Some(pull_request), timings))
}

/// `read_pull_request` (5.7.2): the pull request of the branch of `place`
/// (`branch_listed`) with its title, body, comments, reviews and checks,
/// from `gh pr view <number> --repo <repo> --json DETAILS_VIEW` and
/// `details_of`. A branch with none: an empty answer. Reads only.
pub async fn read_pull_request(place: Place<'_>) -> Result<pb::PullRequestDetails, EngineError> {
    Ok(read_with_timings(place).await?.0)
}

pub(crate) async fn read_with_timings(place: Place<'_>) -> Result<(pb::PullRequestDetails, Vec<pb::CheckTiming>), EngineError> {
    let Some(mut pull_request) = branch_listed(place).await? else {
        return Ok((pb::PullRequestDetails::default(), Vec::new()));
    };
    let json = viewed(
        place.tools,
        place.worktree,
        place.env,
        place.repo,
        pull_request.number,
        DETAILS_VIEW,
    )
    .await?;
    let timings = fill(&mut pull_request, &json)?;
    Ok((details_of(&json, pull_request)?, timings))
}

/// The details of 5.7.2 rule 3 from the object that `gh pr view … --json
/// DETAILS_VIEW` printed, around `pull_request` (already filled). Pure.
///
/// - Not JSON or not an object: `TOOL_FAILED` with `GH_FAILED`.
/// - `title`: cut at `PR_TITLE_MAX` characters. `body`: at
///   `PR_BODY_MAX_BYTES`, at a character border.
/// - `comments` (`author.login`, `body`, `createdAt`, `url`) and `reviews`
///   (`author.login`, `state`, `body`, `submittedAt`), each in GitHub's
///   order (oldest first): the last `PR_COMMENTS_MAX`, with `cut` true
///   when some were left out. A missing list, or one that is no list, is
///   empty; an entry that is no object is skipped. Each body is cut at
///   `PR_COMMENT_MAX_BYTES`.
/// - Only GitHub's words and forms reach a client, as in `review_of`: a
///   review `state` not in `REVIEW_STATES`, a time that is not of the form
///   `2026-12-05T10:00:00Z`, and a URL that is not `https://` are empty.
pub fn details_of(json: &str, pull_request: pb::PullRequest) -> Result<pb::PullRequestDetails, EngineError> {
    let value: Value = serde_json::from_str(json).map_err(|_| failed(GH_FAILED))?;
    let object = value.as_object().ok_or_else(|| failed(GH_FAILED))?;
    let mut title = text_field(object, "title");
    if let Some((end, _)) = title.char_indices().nth(PR_TITLE_MAX) {
        title.truncate(end);
    }
    let mut body = text_field(object, "body");
    shorten(&mut body, PR_BODY_MAX_BYTES);
    let (comments, comments_cut) = newest(object.get("comments"), |entry| pb::PullRequestComment {
        author: author_of(entry),
        body: comment_body(entry),
        created_at: time_of(entry, "createdAt"),
        url: safe_url(entry.get("url")),
    });
    let (reviews, reviews_cut) = newest(object.get("reviews"), |entry| pb::PullRequestReview {
        author: author_of(entry),
        state: Some(text_field(entry, "state"))
            .filter(|word| REVIEW_STATES.contains(&word.as_str()))
            .unwrap_or_default(),
        body: comment_body(entry),
        submitted_at: time_of(entry, "submittedAt"),
    });
    Ok(pb::PullRequestDetails {
        pull_request: Some(pull_request),
        title,
        body,
        comments,
        reviews,
        cut: comments_cut || reviews_cut,
    })
}

/// The last `PR_COMMENTS_MAX` objects of a JSON list, made with `make`,
/// and whether some were left out.
fn newest<T>(list: Option<&Value>, make: impl Fn(&serde_json::Map<String, Value>) -> T) -> (Vec<T>, bool) {
    let entries: Vec<_> = list
        .and_then(Value::as_array)
        .map(|list| list.iter().filter_map(Value::as_object).collect())
        .unwrap_or_default();
    let skip = entries.len().saturating_sub(PR_COMMENTS_MAX);
    (entries[skip..].iter().map(|entry| make(entry)).collect(), skip > 0)
}

/// `author.login` of a comment or a review. GitHub gives none for a
/// deleted account.
fn author_of(entry: &serde_json::Map<String, Value>) -> String {
    entry
        .get("author")
        .and_then(Value::as_object)
        .map(|author| text_field(author, "login"))
        .unwrap_or_default()
}

/// `body` of a comment or a review, cut at `PR_COMMENT_MAX_BYTES`.
fn comment_body(entry: &serde_json::Map<String, Value>) -> String {
    let mut body = text_field(entry, "body");
    shorten(&mut body, PR_COMMENT_MAX_BYTES);
    body
}

/// A time of GitHub (`2026-12-05T10:00:00Z`, also with a fraction or an
/// offset), or an empty text.
fn time_of(entry: &serde_json::Map<String, Value>, key: &str) -> String {
    let time = text_field(entry, key);
    let fine = (20..=GITHUB_TIME_MAX_BYTES).contains(&time.len())
        && time.as_bytes()[4] == b'-'
        && time.bytes().all(|b| b.is_ascii_digit() || b"-:.+TZ".contains(&b));
    if fine { time } else { String::new() }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e4173_times_follow_the_exact_winner_in_name_order() {
        let view = serde_json::json!({"statusCheckRollup":[
            {"name":"z", "status":"in_progress", "startedAt":"2026-12-05T11:00:00Z", "completedAt":"0001-01-01T00:00:00Z"},
            {"name":"a", "status":"COMPLETED", "conclusion":"SUCCESS", "startedAt":"2026-12-05T09:00:00Z", "completedAt":"2026-12-05T09:01:00Z"},
            {"name":"b", "status":"COMPLETED", "conclusion":"NEUTRAL", "startedAt":"2026-12-05T10:00:00.123+01:00", "completedAt":"2026-12-05T10:00:30.654+01:00"},
            {"name":"a", "status":"COMPLETED", "conclusion":"FAILURE", "startedAt":"2026-12-05T10:00:00Z", "completedAt":"2026-12-05T10:03:00Z"},
            {"name":"c", "status":"IN_PROGRESS", "startedAt":"2026-12-05T10:00:00Z"},
            {"context":"c", "state":"PENDING", "startedAt":"2026-12-05T10:00:00Z"}
        ]});
        let (checks, counts, times) = checks_with_timings(&view.to_string()).expect("fixture");
        assert_eq!(
            checks.iter().map(|check| check.name.as_str()).collect::<Vec<_>>(),
            ["a", "b", "c", "z"]
        );
        assert_eq!((counts.failed, counts.passed, counts.pending), (1, 1, 2));
        assert_eq!(times.len(), checks.len());
        assert_eq!(checks[0].state(), CheckState::Failed);
        assert_eq!(times[0].started_at, "2026-12-05T10:00:00Z");
        assert_eq!(times[0].completed_at, "2026-12-05T10:03:00Z");
        assert_eq!(times[1].started_at, "2026-12-05T10:00:00.123+01:00");
        assert_eq!(times[1].completed_at, "2026-12-05T10:00:30.654+01:00");
        assert_eq!(times[2], pb::CheckTiming::default());
        assert_eq!(times[3].started_at, "2026-12-05T11:00:00Z");
        assert!(times[3].completed_at.is_empty());
    }

    #[test]
    fn e4173_no_times_inferred_for_incomplete_invalid_or_ineligible_checks() {
        let start = "2026-12-05T10:00:00Z";
        let end = "2026-12-05T10:03:00Z";
        let view = serde_json::json!({"statusCheckRollup":[
            {"name":"a", "status":"QUEUED", "startedAt":start},
            {"name":"b", "status":"COMPLETED", "conclusion":"SUCCESS", "startedAt":start},
            {"name":"c", "status":"COMPLETED", "conclusion":"FAILURE", "completedAt":end},
            {"name":"d", "status":"COMPLETED", "conclusion":"SKIPPED", "startedAt":start, "completedAt":end},
            {"name":"e", "status":"COMPLETED", "conclusion":"CANCELLED", "startedAt":start, "completedAt":end},
            {"name":"f", "status":"IN_PROGRESS", "startedAt":"0001-01-01T00:00:00Z"},
            {"name":"g", "status":"IN_PROGRESS", "startedAt":"2026-0000000000000000000000Z"},
            {"name":"h", "status":"IN_PROGRESS", "startedAt":"2026-12-05T10:00:00.12345678901234567Z"},
            {"name":"i", "status":"COMPLETED", "conclusion":"SUCCESS", "startedAt":start, "completedAt":"0001-01-01T00:00:00Z"},
            {"__typename":"StatusContext", "context":"j", "state":"SUCCESS", "startedAt":start, "completedAt":end}
        ]});
        let (checks, _, times) = checks_with_timings(&view.to_string()).expect("fixture");
        assert!(!checks.is_empty() && times.is_empty());
    }

    #[test]
    fn e4173_timing_cut_keeps_full_counts_and_omits_all_empty_rows() {
        let mut rows: Vec<_> = (0..CHECKS_MAX)
            .map(|i| serde_json::json!({"name":i.to_string(), "status":"QUEUED"}))
            .collect();
        rows.insert(
            0,
            serde_json::json!({"name":"last", "status":"IN_PROGRESS", "startedAt":"2026-12-05T10:00:00Z"}),
        );
        let view = serde_json::json!({"statusCheckRollup":rows});
        let (checks, counts, times) = checks_with_timings(&view.to_string()).expect("fixture");
        assert_eq!(checks.len(), CHECKS_MAX);
        assert_eq!(counts.pending as usize, CHECKS_MAX + 1);
        assert!(times.is_empty());
    }

    #[test]
    fn e44c_conflicts_only_for_an_open_pr_that_github_calls_conflicting() {
        let open = PullRequestState::Open as i32;
        let draft = PullRequestState::Draft as i32;
        assert!(conflicts_of(r#"{"mergeable":"CONFLICTING","statusCheckRollup":[]}"#, open));
        assert!(conflicts_of(r#"{"mergeable":"CONFLICTING"}"#, draft));
        for json in [
            r#"{"mergeable":"MERGEABLE"}"#,
            r#"{"mergeable":"UNKNOWN"}"#,
            r#"{"mergeable":null}"#,
            "{}",
            "not json",
        ] {
            assert!(!conflicts_of(json, open), "{json}");
        }
        for state in [PullRequestState::Merged, PullRequestState::Closed, PullRequestState::Unspecified] {
            assert!(!conflicts_of(r#"{"mergeable":"CONFLICTING"}"#, state as i32));
        }
    }

    #[test]
    fn e44_the_push_of_a_branch_is_a_list_of_arguments() {
        let plain = push_args("caracas", false);
        assert_eq!(plain, ["push", "--porcelain", "-u", "origin", "caracas:caracas"]);
        assert!(!plain.iter().any(|arg| arg == "--force" || arg == "--no-verify"));

        let forced = push_args("caracas", true);
        assert_eq!(
            forced,
            [
                "push",
                "--porcelain",
                "--force-with-lease=caracas",
                "--force-if-includes",
                "-u",
                "origin",
                "caracas:caracas",
            ]
        );
        // Never a plain `--force`, never `--no-verify`, and the lease has
        // no value after the name of the branch.
        assert!(
            !forced
                .iter()
                .any(|arg| arg == "--force" || arg == "--no-verify" || arg == "--force-with-lease")
        );
        assert!(
            !forced
                .windows(2)
                .any(|pair| pair[0].starts_with("--force-with-lease=") && pair[1] == "caracas")
        );
    }

    /// Card E3010 (CONTRACTS-30.md 5.2): the push of one commit names the
    /// commit and the whole ref of the branch, and nothing that forces.
    #[test]
    fn e3010_the_push_of_one_commit_is_that_commit_to_the_branch() {
        let sha = "0123456789abcdef0123456789abcdef01234567";
        let args = commit_push_args(sha, "marc/caracas");
        assert_eq!(args, ["push", "--porcelain", "origin", &format!("{sha}:refs/heads/marc/caracas")]);
        assert!(
            !args
                .iter()
                .any(|arg| arg.starts_with("--force") || arg == "--no-verify" || arg == "-u")
        );
    }

    #[test]
    fn e44_the_number_of_a_new_pull_request_comes_from_the_last_address() {
        assert_eq!(
            number_from_create("Creating pull request for caracas into main in acme/app\n\nhttps://github.com/acme/app/pull/7\n\n\n"),
            Some(7)
        );
        assert_eq!(number_from_create("https://github.com/acme/app/pull/12\n"), Some(12));
        // The last line is no address.
        assert_eq!(number_from_create("https://github.com/acme/app/pull/7\nDone\n"), None);
        assert_eq!(number_from_create(""), None);
        assert_eq!(number_from_create("Creating pull request\n"), None);
        // Not `https://`, not digits, or zero.
        assert_eq!(number_from_create("http://github.com/acme/app/pull/7\n"), None);
        assert_eq!(number_from_create("https://github.com/acme/app/pull/x\n"), None);
        assert_eq!(number_from_create("https://github.com/acme/app/pull/0\n"), None);
    }

    #[test]
    fn e44_a_check_with_no_started_at_is_the_oldest() {
        let rollup = serde_json::json!({"statusCheckRollup": [
            {"__typename": "CheckRun", "name": "test", "workflowName": "CI", "status": "COMPLETED",
             "conclusion": "FAILURE", "startedAt": null},
            {"__typename": "CheckRun", "name": "test", "workflowName": "CI", "status": "COMPLETED",
             "conclusion": "SUCCESS", "startedAt": "2026-11-12T10:00:00Z"},
        ]});
        let (checks, counts) = checks_of(&rollup.to_string()).expect("the checks");
        assert_eq!(
            checks,
            [pb::Check {
                name: "CI / test".into(),
                state: CheckState::Passed as i32,
                url: String::new(),
            }]
        );
        assert_eq!(
            counts,
            CheckCounts {
                passed: 1,
                failed: 0,
                pending: 0,
            }
        );

        // A null time is the oldest: a fresh one beats it.
        let rollup = serde_json::json!({"statusCheckRollup": [
            {"__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "SUCCESS", "startedAt": null},
            {"__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "FAILURE", "startedAt": "2026-11-12T10:00:00Z"},
        ]});
        let (checks, _) = checks_of(&rollup.to_string()).expect("the checks");
        assert_eq!(checks[0].state, CheckState::Failed as i32);
    }

    #[test]
    fn e44_a_number_that_is_a_text_or_negative_makes_no_pull_request() {
        let list = serde_json::json!([
            {"number": "12", "headRefName": "caracas", "state": "OPEN", "isCrossRepository": false},
            {"number": -5, "headRefName": "lima", "state": "OPEN", "isCrossRepository": false},
            {"number": 3.5, "headRefName": "quito", "state": "OPEN", "isCrossRepository": false},
        ]);
        assert_eq!(pull_requests_of(&list.to_string()).expect("the list"), HashMap::new());
    }

    #[test]
    fn e44_an_error_of_a_run_that_did_not_end_has_its_fixed_text() {
        // A push that did not end in time is `PUSH_TOO_LONG`.
        let error = EngineError::new(ErrorCode::ToolFailed, "git push did not end in 300 seconds");
        let answer = push_failure(&error);
        assert_eq!((answer.code, answer.message.as_str()), (ErrorCode::ToolFailed, PUSH_TOO_LONG));
        // The same error of `gh` is `NO_ANSWER`.
        let error = EngineError::new(ErrorCode::ToolFailed, "gh pr list did not end in 120 seconds");
        let answer = gh_failure(&error);
        assert_eq!((answer.code, answer.message.as_str()), (ErrorCode::ToolFailed, NO_ANSWER));
        // A run that did not start is not a time limit.
        let error = EngineError::new(ErrorCode::ToolFailed, "gh pr create did not start: no such file");
        assert_eq!(gh_failure(&error).message, GH_FAILED);
    }

    #[test]
    fn e44d_each_method_has_its_flag_and_no_method_has_none() {
        assert_eq!(merge_flag(MergeMethod::Merge as i32), Some("--merge"));
        assert_eq!(merge_flag(MergeMethod::Squash as i32), Some("--squash"));
        assert_eq!(merge_flag(MergeMethod::Rebase as i32), Some("--rebase"));
        assert_eq!(merge_flag(MergeMethod::Unspecified as i32), None);
        assert_eq!(merge_flag(42), None);
    }

    #[test]
    fn e44d_a_merge_is_refused_in_the_order_of_the_rules() {
        let fine = pb::PullRequest {
            number: 1,
            state: PullRequestState::Open as i32,
            merge_state: "CLEAN".into(),
            ..Default::default()
        };
        assert_eq!(merge_refusal(&fine), None);
        for word in MERGEABLE_STATES {
            assert_eq!(
                merge_refusal(&pb::PullRequest {
                    merge_state: word.into(),
                    ..fine.clone()
                }),
                None,
                "{word}"
            );
        }
        // A draft with conflicts and a failed check: the draft first.
        let all = pb::PullRequest {
            state: PullRequestState::Draft as i32,
            conflicts: true,
            checks_failed: 1,
            merge_state: "BLOCKED".into(),
            ..fine.clone()
        };
        assert_eq!(merge_refusal(&all), Some(MERGE_DRAFT));
        let open = pb::PullRequest {
            state: PullRequestState::Open as i32,
            ..all
        };
        assert_eq!(merge_refusal(&open), Some(MERGE_CONFLICTS));
        assert_eq!(
            merge_refusal(&pb::PullRequest {
                conflicts: false,
                ..open.clone()
            }),
            Some(MERGE_CHECKS)
        );
        let pending = pb::PullRequest {
            checks_pending: 2,
            ..fine.clone()
        };
        assert_eq!(merge_refusal(&pending), Some(MERGE_CHECKS));
        for word in ["BLOCKED", "BEHIND", "UNKNOWN", "DRAFT", ""] {
            assert_eq!(
                merge_refusal(&pb::PullRequest {
                    merge_state: word.into(),
                    ..fine.clone()
                }),
                Some(MERGE_BLOCKED),
                "{word}"
            );
        }
    }

    #[test]
    fn e44d_the_head_of_a_pull_request_is_a_commit_id_or_nothing() {
        let sha1 = "0123456789abcdef0123456789abcdef01234567";
        let sha256 = "a".repeat(64);
        assert_eq!(head_of(&json_of("headRefOid", sha1)).as_deref(), Some(sha1));
        assert_eq!(head_of(&json_of("headRefOid", &sha256)), Some(sha256));
        for bad in [
            "",
            "abc",
            &sha1.to_uppercase(),
            &format!("{sha1}0"),
            "--upload-pack=x0123456789abcdef0123456789abcdef",
        ] {
            assert_eq!(head_of(&json_of("headRefOid", bad)), None, "{bad}");
        }
        assert_eq!(head_of("{}"), None);
        assert_eq!(head_of("not json"), None);
    }

    fn json_of(key: &str, value: &str) -> String {
        serde_json::json!({ key: value }).to_string()
    }

    #[test]
    fn e44d_the_details_cut_the_title_and_the_bodies_at_a_character_border() {
        let title = "é".repeat(PR_TITLE_MAX + 5);
        let body = "é".repeat(PR_BODY_MAX_BYTES);
        let comment = "é".repeat(PR_COMMENT_MAX_BYTES);
        let json = serde_json::json!({
            "title": title, "body": body,
            "comments": [{"author": {"login": "ana"}, "body": comment, "createdAt": "2026-12-05T10:00:00.123+01:00"}, "not an object"],
            "reviews": "not a list",
        });
        let pull_request = pb::PullRequest {
            number: 7,
            ..Default::default()
        };
        let details = details_of(&json.to_string(), pull_request.clone()).expect("the details");
        assert_eq!(details.pull_request, Some(pull_request.clone()));
        assert_eq!(details.title.chars().count(), PR_TITLE_MAX);
        assert_eq!(details.body.len(), PR_BODY_MAX_BYTES);
        assert_eq!(details.comments.len(), 1);
        assert_eq!(details.comments[0].body.len(), PR_COMMENT_MAX_BYTES);
        assert_eq!(details.comments[0].created_at, "2026-12-05T10:00:00.123+01:00");
        assert_eq!(
            (details.comments[0].url.as_str(), details.reviews.len(), details.cut),
            ("", 0, false)
        );
        // Not an object: `GH_FAILED`.
        for bad in ["[]", "not json", "3"] {
            let error = details_of(bad, pull_request.clone()).expect_err(bad);
            assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, GH_FAILED));
        }
    }

    #[test]
    fn e44d_a_time_is_one_of_github_or_nothing() {
        let entry = |time: &str| serde_json::json!({ "at": time }).as_object().cloned().expect("an object");
        for fine in ["2026-12-05T10:00:00Z", "2026-12-05T10:00:00.5Z", "2026-12-05T10:00:00+01:00"] {
            assert_eq!(time_of(&entry(fine), "at"), fine);
        }
        for bad in ["", "yesterday", "2026-12-05", "20261205T100000Z<script>", "1-2-3-4-5-6-7-8-9-10-11"] {
            assert_eq!(time_of(&entry(bad), "at"), "", "{bad}");
        }
    }

    /// CONTRACTS-17.md 8.2: the two words of GitHub, and only the words it lists.
    #[test]
    fn e1711_the_review_and_the_merge_state_are_words_that_github_lists() {
        let both = r#"{"statusCheckRollup":[],"reviewDecision":"CHANGES_REQUESTED","mergeStateStatus":"BEHIND"}"#;
        assert_eq!(review_of(both), ("CHANGES_REQUESTED".to_string(), "BEHIND".to_string()));
        for word in REVIEW_DECISIONS {
            let json = serde_json::json!({ "reviewDecision": word }).to_string();
            assert_eq!(review_of(&json), (word.to_string(), String::new()));
        }
        for word in MERGE_STATES {
            let json = serde_json::json!({ "mergeStateStatus": word }).to_string();
            assert_eq!(review_of(&json), (String::new(), word.to_string()));
        }
        // None (gh prints an empty text), another word, another kind, no JSON.
        for json in [
            r#"{"reviewDecision":"","mergeStateStatus":""}"#,
            r#"{"reviewDecision":"approved","mergeStateStatus":"<b>CLEAN</b>"}"#,
            r#"{"reviewDecision":null,"mergeStateStatus":3}"#,
            r#"{"statusCheckRollup":[]}"#,
            r#"["APPROVED"]"#,
            "not json",
        ] {
            assert_eq!(review_of(json), (String::new(), String::new()), "{json}");
        }
    }
}
