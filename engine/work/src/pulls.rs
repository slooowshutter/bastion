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

// The stubs do not use their arguments. Card E44 removes this line, and the
// `dead_code` line of each private constant below.
#![allow(unused_variables)]

use std::collections::HashMap;
use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::git::Env;
use crate::tools::Tools;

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

/// The start of the name of the body file of `gh pr create`, in `tmp`. The
/// whole name is this plus a new UUID.
#[allow(dead_code)]
const BODY_PREFIX: &str = "pitwall-pr-";

/// The start of the name of a file that holds an output of `gh`, in `tmp`.
#[allow(dead_code)]
const OUTPUT_PREFIX: &str = "pitwall-gh-";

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
    not_built("E44")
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
    not_built("E44")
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
    not_built("E44")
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
    not_built("E44")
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
/// 3. Else its checks: `gh pr view <number> --repo <repo> --json statusCheckRollup`
///    with `run_to_file` into a new file `<tmp>/<OUTPUT_PREFIX><uuid>`
///    (the output can be long; `pitwall_protocol::ids::new_id`), then
///    `checks_of`. They fill `checks`, `checks_passed`, `checks_failed` and
///    `checks_pending` of the pull request.
///
/// **A run of `gh` that fails**, here and in every function below:
/// `TOOL_FAILED` with the message `gh_error(status, stderr)` when it ended
/// with a status that is not 0; `NO_ANSWER` when it did not end in time
/// (the message of the error of `run` holds `did not end`); `GH_FAILED`
/// when it did not start, and when its output cannot be read.
pub async fn open_pull_request(place: Place<'_>) -> Result<Option<pb::PullRequest>, EngineError> {
    not_built("E44")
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
    not_built("E44")
}

/// `push_branch` (5.2): `push(place, force)`, whose error is returned, and
/// then `open_pull_request(place)`.
///
/// `Ok(Some(_))`: the push worked and the branch has an open pull request,
/// which is the answer. `Ok(None)`: the push worked and it has none (the
/// engine answers `done`). An error of `open_pull_request` is not the
/// error of the push: it goes to the log, and the answer is `Ok(None)`.
pub async fn push_branch(place: Place<'_>, force: bool) -> Result<Option<pb::PullRequest>, EngineError> {
    not_built("E44")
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
/// 2. `git rev-list --count origin/<base_branch>..HEAD` in the
///    worktree (`run`, `TOOL_TIMEOUT`). A count of 0, a status that is not
///    0 (no such ref) and an output that is no number: `FAILED_PRECONDITION`
///    with `NO_COMMIT`. A run that did not start or did not end:
///    `TOOL_FAILED` with `PUSH_FAILED`.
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
/// 7. **The read back**: `gh pr view <number> --repo <repo> --json number,url,state,isDraft,statusCheckRollup`
///    with `run_to_file` into `tmp`. The answer is built from that one
///    object: `number`, `url` and the state by the rules of
///    `pull_requests_of`, the checks and the counts by `checks_of`.
///    `existed` is false. An object with no `number` above 0:
///    `TOOL_FAILED` with `GH_FAILED`. When this read fails the pull
///    request exists all the same: the error is returned, and the next
///    click of the owner finds it with `existed` true.
pub async fn create_pull_request(place: Place<'_>, title: &str, body: &str, draft: bool) -> Result<pb::PullRequest, EngineError> {
    not_built("E44")
}

/// One round of 5.4 for one project: its pull requests, by branch.
///
/// `main` is the main folder of the project: `gh` runs in it, with `env`
/// (the environment of the project: its login). `branches` are the
/// branches of the workspaces that a client watches now. `tmp` is a folder
/// that exists.
///
/// 1. **The list**: `gh pr list --repo <repo> --state all --limit <PR_LIST_MAX> --json number,url,state,isDraft,headRefName,isCrossRepository,updatedAt`,
///    with `run_to_file` into a new file `<tmp>/<OUTPUT_PREFIX><uuid>` and
///    `TOOL_TIMEOUT`. `pull_requests_of` of the file gives the answer.
/// 2. **The checks**, for each branch of `branches` that has a pull request
///    in the answer, one after the other:
///    `gh pr view <number> --repo <repo> --json statusCheckRollup`, with
///    `run_to_file` too, then `checks_of`. They fill `checks`,
///    `checks_passed`, `checks_failed` and `checks_pending` of that pull
///    request. The pull request of a branch that is not in `branches`
///    stays with no checks.
/// 3. Every file of `tmp` is removed before the function returns.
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
    tmp: &Path,
) -> Result<HashMap<String, pb::PullRequest>, EngineError> {
    not_built("E44")
}
