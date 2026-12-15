//! Preparation and confirmation read the same number directly.
//! It never looks up a replacement pull request by branch.
use super::*;
use crate::project_file::check_branch_name;

const FIELDS: &str = "number,url,state,isDraft,isCrossRepository,headRefName,baseRefName,headRefOid,statusCheckRollup,mergeable,reviewDecision,mergeStateStatus";
pub(crate) const CHANGED: &str = "The workspace or pull request changed. Review it again.";
pub(crate) const UNCERTAIN: &str = "GitHub accepted the merge request. The result could not be verified.";

pub(crate) fn uncertain(error: EngineError) -> EngineError {
    tracing::warn!(code = ?error.code, "could not verify the merge after GitHub accepted it");
    failed(UNCERTAIN)
}

struct Observation {
    pull: pb::PullRequest,
    timings: Vec<pb::CheckTiming>,
    base: String,
    head: String,
}

// The ordinary display parser intentionally skips unknown entries and coalesces
// names. Neither a lost observation nor a full, possibly cut page is proof of CI.
fn valid_check(entry: &Value) -> bool {
    let named = |key: &str| {
        entry[key]
            .as_str()
            .is_some_and(|s| !s.trim().is_empty() && !s.contains(char::is_control))
    };
    match entry["__typename"].as_str() {
        Some("CheckRun") => {
            named("name")
                && entry
                    .get("workflowName")
                    .is_none_or(|name| name.as_str().is_some_and(|s| !s.contains(char::is_control)))
                && entry["status"] == "COMPLETED"
                && matches!(entry["conclusion"].as_str(), Some("SUCCESS" | "NEUTRAL" | "SKIPPED"))
        }
        Some("StatusContext") => named("context") && entry["state"] == "SUCCESS",
        _ => false,
    }
}

fn observation(json: &str, repo: &str, branch: &str, number: u32, readback: bool) -> Result<Observation, EngineError> {
    let row: Value = serde_json::from_str(json).map_err(|_| failed(GH_FAILED))?;
    let url = format!("https://github.com/{repo}/pull/{number}");
    if number_of(row.get("number")) != Some(number)
        || row["url"].as_str() != Some(url.as_str())
        || row["isCrossRepository"].as_bool() != Some(false)
        || row["headRefName"] != branch
    {
        return Err(refused(CHANGED));
    }
    let base = row["baseRefName"].as_str().ok_or_else(|| failed(GH_FAILED))?;
    if base == branch || check_branch_name(base).is_err() {
        return Err(failed(GH_FAILED));
    }
    let state = row["state"].as_str().ok_or_else(|| failed(GH_FAILED))?;
    if state != "OPEN" && !(readback && state == "MERGED") {
        return Err(refused(NO_OPEN_PULL_REQUEST));
    }
    let draft = row["isDraft"].as_bool().ok_or_else(|| failed(GH_FAILED))?;
    let mut pull = pb::PullRequest {
        number,
        url,
        state: state_of(Some(state), draft),
        ..Default::default()
    };
    let checks = row["statusCheckRollup"].as_array().ok_or_else(|| failed(GH_FAILED))?;
    if checks.len() >= CHECKS_MAX {
        return Err(refused(MERGE_BLOCKED));
    }
    let timings = fill(&mut pull, json)?;
    if !readback {
        if let Some(reason) = merge_refusal(&pull) {
            return Err(refused(reason));
        }
        if row["mergeable"] != "MERGEABLE" || !matches!(row["reviewDecision"].as_str(), Some("" | "APPROVED")) {
            return Err(refused(MERGE_BLOCKED));
        }
    }
    if readback
        && (!matches!(row["mergeable"].as_str(), Some("MERGEABLE" | "CONFLICTING" | "UNKNOWN"))
            || row["reviewDecision"].as_str() != Some(pull.review_decision.as_str())
            || pull.merge_state.is_empty())
    {
        return Err(failed(GH_FAILED));
    }
    if draft || checks.len() != pull.checks.len() || !checks.iter().all(valid_check) {
        return Err(refused(MERGE_BLOCKED));
    }
    let head = head_of(json)
        .filter(|oid| oid.bytes().any(|b| b != b'0'))
        .ok_or_else(|| failed(GH_FAILED))?;
    Ok(Observation {
        pull,
        timings,
        base: base.to_string(),
        head,
    })
}

async fn inspect(place: Place<'_>, number: u32, readback: bool) -> Result<Observation, EngineError> {
    let json = viewed(place.tools, place.worktree, place.env, place.repo, number, FIELDS).await?;
    let current = observation(&json, place.repo, place.branch, number, readback)?;
    if branch_head(place).await? != current.head {
        return Err(refused(MERGE_NOT_PUSHED));
    }
    Ok(current)
}

pub(crate) async fn verify(place: Place<'_>, number: u32) -> Result<(String, String), EngineError> {
    let current = inspect(place, number, false).await?;
    Ok((current.base, current.head))
}

pub(crate) async fn merge(
    place: Place<'_>,
    target: &pb::PullMergeTarget,
    flag: &str,
) -> Result<(pb::PullRequest, Vec<pb::CheckTiming>), EngineError> {
    merge_at(place, target.number, flag, &target.head).await?;
    let current = inspect(place, target.number, true).await.map_err(uncertain)?;
    if current.base != target.base || current.head != target.head {
        return Err(failed(UNCERTAIN));
    }
    Ok((current.pull, current.timings))
}
