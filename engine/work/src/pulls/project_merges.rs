//! E4447. One private GitHub read, independent of workspaces and watched branches.
use super::*;
use crate::engine::{Engine, organization_env};
use bastion_core::Paths;
use bastion_protocol::ids::is_valid_id;
use std::collections::HashSet;

const UNAVAILABLE: &str = "The GitHub project or its login is unavailable.";

// Fields which must remain stable in addition to the identities in the request.
#[derive(PartialEq, Eq)]
struct Source {
    origin: String,
    repo: String,
    main_path: String,
    login_created_ms: u64,
}

impl Engine {
    async fn project_merge_source(&self, target: &pb::ReadProjectMerges) -> Result<Source, EngineError> {
        let ids = target.clone();
        let (project, organization, login) = self
            .store_blocking(move |engine| {
                engine.store(|store| {
                    Ok((
                        store.project(&ids.project_id)?,
                        store.organization(&ids.organization_id)?,
                        store.git_login(&ids.git_login_id)?,
                    ))
                })
            })
            .await
            .map_err(|error| {
                tracing::warn!(code = ?error.code, "could not read the project merge source");
                refused(UNAVAILABLE)
            })?;
        let (Some(project), Some(organization), Some(login)) = (project, organization, login) else {
            return Err(refused(UNAVAILABLE));
        };
        let repo = github_repo(&project.origin_url).ok_or_else(|| refused(UNAVAILABLE))?;
        if project.chief
            || project.kind != pb::ProjectKind::Git
            || project.project_id != target.project_id
            || project.created_ms != target.project_created_ms
            || project.organization_id != target.organization_id
            || organization.organization_id != target.organization_id
            || organization.created_ms != target.organization_created_ms
            || organization.git_login_id != target.git_login_id
            || login.git_login_id != target.git_login_id
            || login.created_ms == 0
            || repo != target.repo
            || !Path::new(&project.main_path).is_absolute()
        {
            return Err(refused(UNAVAILABLE));
        }
        Ok(Source {
            origin: project.origin_url,
            repo,
            main_path: project.main_path,
            login_created_ms: login.created_ms,
        })
    }

    pub(crate) async fn read_project_merges(&self, target: pb::ReadProjectMerges) -> Result<pb::ProjectMerges, EngineError> {
        if !is_valid_id(&target.project_id)
            || !is_valid_id(&target.organization_id)
            || !is_valid_id(&target.git_login_id)
            || target.project_created_ms == 0
            || target.organization_created_ms == 0
        {
            return Err(EngineError::invalid("Invalid project merge target."));
        }
        let day = search_day(target.from_ms)?;
        let source = self.project_merge_source(&target).await?;
        let env = merge_env(self.paths(), &target);
        let args = [
            "pr",
            "list",
            "--repo",
            &source.repo,
            "--state",
            "merged",
            "--search",
            &format!("merged:>={day}"),
            "--limit",
            &PR_LIST_MAX.to_string(),
            "--json",
            "number,url,state,isCrossRepository,mergedAt",
        ];
        let tools = self.tools().map_err(|error| gh_failure(&error))?;
        let output = gh_whole(tools, &args, Path::new(&source.main_path), &env).await?;
        let (merges, cut) = parse_merges(&output, &source.repo, &day)?;
        if self.project_merge_source(&target).await? != source {
            return Err(refused(UNAVAILABLE));
        }
        Ok(pb::ProjectMerges {
            target: Some(target),
            merges,
            cut,
        })
    }
}

fn merge_env(paths: &Paths, target: &pb::ReadProjectMerges) -> Vec<(String, String)> {
    let mut env = organization_env(paths, &target.organization_id, &target.git_login_id);
    // Inherited tokens and host selection can override the login in GH_CONFIG_DIR.
    env.extend([
        ("GH_HOST".into(), "github.com".into()),
        ("GH_TOKEN".into(), String::new()),
        ("GITHUB_TOKEN".into(), String::new()),
    ]);
    env
}

fn search_day(from_ms: u64) -> Result<String, EngineError> {
    let time = crate::chats::local_time(from_ms, None);
    time.split_once(' ')
        .filter(|(day, _)| from_ms > 0 && day.len() == "YYYY-MM-DD".len())
        .map(|(day, _)| day.to_owned())
        .ok_or_else(|| EngineError::invalid("Invalid project merge date."))
}

// Typed fields reject repeated keys instead of silently accepting the last
// value. Flattening requires an object and ignores unrelated output fields.
#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct MergeRow {
    number: u64,
    url: String,
    state: String,
    is_cross_repository: bool,
    merged_at: String,
    #[serde(flatten)]
    _extra: HashMap<String, serde::de::IgnoredAny>,
}

fn parse_merges(json: &str, repo: &str, day: &str) -> Result<(Vec<pb::ProjectMerge>, bool), EngineError> {
    let invalid = || failed(GH_FAILED);
    let rows: Vec<MergeRow> = serde_json::from_str(json).map_err(|_| invalid())?;
    if rows.len() > PR_LIST_MAX {
        return Err(invalid());
    }
    let cut = rows.len() == PR_LIST_MAX;
    let mut seen = HashSet::new();
    let mut merges = Vec::new();
    for row in rows {
        let number = row.number;
        let owner_name = row
            .url
            .strip_prefix("https://github.com/")
            .and_then(|path| path.strip_suffix(&format!("/pull/{number}")))
            .ok_or_else(invalid)?;
        if number == 0 || !seen.insert(number) || !owner_name.eq_ignore_ascii_case(repo) || row.state != "MERGED" {
            return Err(invalid());
        }
        let stamp = serde_json::Map::from_iter([("mergedAt".into(), Value::String(row.merged_at))]);
        let merged_at = check_time(&stamp, "mergedAt");
        if !valid_merge_time(&merged_at, day) {
            return Err(invalid());
        }
        if !row.is_cross_repository {
            merges.push(pb::ProjectMerge { number, merged_at });
        }
    }
    Ok((merges, cut))
}

// check_time has verified the fixed-width shape. Only UTC dates can be
// compared directly with the search day, and every date must exist.
fn valid_merge_time(time: &str, day: &str) -> bool {
    if !time.ends_with('Z') || time < day {
        return false;
    }
    let mut parts = time.split(['-', 'T', ':', '.', 'Z']);
    let [Some(year), Some(month), Some(date), Some(hour), Some(minute), Some(second)] =
        std::array::from_fn::<_, 6, _>(|_| parts.next().and_then(|s| s.parse::<u32>().ok()))
    else {
        return false;
    };
    let leap = year.is_multiple_of(4) && (!year.is_multiple_of(100) || year.is_multiple_of(400));
    let last = match month {
        2 => 28 + u32::from(leap),
        4 | 6 | 9 | 11 => 30,
        1..=12 => 31,
        _ => return false,
    };
    (1..=last).contains(&date) && hour < 24 && minute < 60 && second < 60
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn row(number: u64, cross: bool) -> Value {
        json!({
            "number": number,
            "url": format!("https://github.com/Owner/Repo/pull/{number}"),
            "state": "MERGED",
            "isCrossRepository": cross,
            "mergedAt": "2024-02-29T00:00:00.123Z"
        })
    }

    #[test]
    fn e4447_only_selected_login_and_host() {
        let paths = Paths::new("/test");
        let target = pb::ReadProjectMerges {
            organization_id: new_id(),
            git_login_id: new_id(),
            ..Default::default()
        };
        let env: HashMap<_, _> = merge_env(&paths, &target).into_iter().collect();
        assert_eq!(env["GH_HOST"], "github.com");
        assert_eq!(env["GH_TOKEN"], "");
        assert_eq!(env["GITHUB_TOKEN"], "");
        assert_eq!(env["GH_CONFIG_DIR"], paths.gh_login(&target.git_login_id).to_string_lossy());
        assert_eq!(env["GIT_CONFIG_GLOBAL"], paths.gitconfig(&target.organization_id).to_string_lossy());
    }

    #[test]
    fn e4447_search_uses_utc_day_with_four_digit_year() -> Result<(), EngineError> {
        assert!(search_day(0).is_err());
        assert_eq!(search_day(1)?, "1970-01-01");
        assert_eq!(search_day(253_402_300_799_999)?, "9999-12-31");
        assert!(search_day(253_402_300_800_000).is_err());
        assert!(search_day(u64::MAX).is_err());
        Ok(())
    }

    #[test]
    fn e4447_page_bound_applies_before_excluding_forks() -> Result<(), EngineError> {
        let mut rows: Vec<_> = (1..=PR_LIST_MAX as u64).map(|number| row(number, true)).collect();
        let parse = |rows: &[Value]| parse_merges(&json!(rows).to_string(), "owner/repo", "2024-02-29");
        assert_eq!(parse(&[])?, (vec![], false));
        assert_eq!(parse(&rows)?, (vec![], true));
        rows.push(row(u64::MAX, false));
        assert!(parse(&rows).is_err());
        let (merges, cut) = parse(&rows[1..])?;
        assert!(cut);
        assert_eq!(
            merges,
            [pb::ProjectMerge {
                number: u64::MAX,
                merged_at: "2024-02-29T00:00:00.123Z".into()
            }]
        );
        Ok(())
    }

    #[test]
    fn e4447_invalid_forks_or_duplicates_invalidate_the_whole_page() {
        let valid = row(1, false);
        let conflict = valid.to_string().replacen('{', r#"{"state":"CLOSED","#, 1);
        assert!(parse_merges(&format!("[{conflict}]"), "owner/repo", "2024-02-29").is_err());
        let reject = |other: Value| {
            let rows = json!([valid, other]);
            assert!(parse_merges(&rows.to_string(), "owner/repo", "2024-02-29").is_err());
        };
        reject(json!([
            2,
            "https://github.com/Owner/Repo/pull/2",
            "MERGED",
            false,
            "2024-02-29T00:00:00Z"
        ]));
        reject(row(1, true));
        reject(row(0, false));
        for (key, value) in [
            ("state", json!("CLOSED")),
            ("isCrossRepository", json!(null)),
            ("number", json!(2.0)),
            ("url", json!("https://github.com/Owner/Repo/pull/02")),
            ("url", json!("https://github.com/Owner/Repo/pull/2?query")),
            ("url", json!("https://github.com/Owner/Other/pull/2")),
            ("mergedAt", json!("2024-02-28T23:59:59Z")),
            ("mergedAt", json!("2024-02-29T00:00:00+00:00")),
            ("mergedAt", json!("2024-02-29T00:00:00.Z")),
            ("mergedAt", json!("2100-02-29T00:00:00Z")),
            ("mergedAt", json!("2024-04-31T00:00:00Z")),
            ("mergedAt", json!("2024-02-29T24:00:00Z")),
            ("mergedAt", json!("2024-02-29T23:60:00Z")),
            ("mergedAt", json!("2024-02-29T23:59:60Z")),
        ] {
            let mut bad = row(2, true);
            bad[key] = value;
            reject(bad);
        }
    }
}
