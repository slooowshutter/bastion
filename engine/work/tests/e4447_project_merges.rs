//! A selected Git project without an open workspace. Both tools are temporary scripts.
mod common;
mod support;

use bastion_core::{Paths, limits::PR_LIST_MAX};
use bastion_net::version::check_command;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ReadProjectMerges, command::Body, command_result::Result as Outcome};
use bastion_store::{GitLoginRow, ProjectRow, Store};
use bastion_term::registry::Upper;
use bastion_work::pulls::GH_FAILED;
use common::engine_world::{EngineWorld, PATIENCE};
use serde_json::{Value, json};
use tokio::fs;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

const GH: &str = r#"
set -e
IFS='|'
printf '%s\n' "$*" >> "$0.calls"
{ read -r login; read -r config; } < configuration
[ "$GH_CONFIG_DIR" = "$login" ] && [ "$GIT_CONFIG_GLOBAL" = "$config" ] && [ "$GH_HOST" = github.com ] || exit 1
if [ -e hold ]; then
  : > waiting
  while [ -e hold ]; do sleep 0.05; done
fi
if [ -e refuse ]; then
  echo "private stdout"
  echo "private stderr $PWD" >&2
  exit 1
fi
cat page
"#;

const PROJECT: &str = "private-main";
const CALLS: &str = "fake-gh.calls";
const MERGED: &str = "2025-01-01T23:30:00Z";

fn row(number: usize, fork: bool) -> Value {
    json!({
        "number":number, "url":format!("https://github.com/owner/repo/pull/{number}"),
        "state":"MERGED", "isCrossRepository":fork, "mergedAt":MERGED
    })
}

async fn store<T: Send + 'static>(w: &EngineWorld, action: impl FnOnce(&Store) -> TestResult<T> + Send + 'static) -> TestResult<T> {
    let shared = w.store.clone();
    tokio::task::spawn_blocking(move || {
        let store = shared.lock().map_err(|_| "store lock")?;
        action(&store)
    })
    .await?
}

async fn world() -> TestResult<(EngineWorld, ReadProjectMerges)> {
    let w = EngineWorld::new_with(GH, true).await;
    fs::write(w.top.join("git-bin/git"), "#!/bin/sh\n: > \"$0.called\"\nexit 1\n").await?;
    let target = ReadProjectMerges {
        project_id: new_id(),
        project_created_ms: 3_000,
        organization_id: new_id(),
        organization_created_ms: 2_000,
        git_login_id: new_id(),
        repo: "Owner/Repo".into(),
        from_ms: 1_735_772_400_000, // Local midnight in UTC+1, 23:00 UTC on January 1.
    };
    let folder = w.main(PROJECT);
    fs::create_dir_all(&folder).await?;
    let paths = Paths::new(w.top.join("root"));
    let login = paths.gh_login(&target.git_login_id);
    let config = paths.gitconfig(&target.organization_id);
    fs::write(folder.join("configuration"), format!("{}\n{}\n", login.display(), config.display())).await?;
    fs::write(folder.join("page"), json!([row(7, true), row(8, false)]).to_string()).await?;
    let t = target.clone();
    store(&w, move |s| {
        s.insert_git_login(&GitLoginRow {
            git_login_id: t.git_login_id.clone(),
            name: "project login".into(),
            created_ms: 1_000,
        })?;
        s.insert_organization(&pb::Organization {
            organization_id: t.organization_id.clone(),
            name: "Team".into(),
            git_login_id: t.git_login_id,
            created_ms: t.organization_created_ms,
            ..Default::default()
        })?;
        s.insert_project(&ProjectRow {
            project_id: t.project_id,
            name: PROJECT.into(),
            organization_id: t.organization_id,
            kind: pb::ProjectKind::Git,
            origin_url: "git@github.com:Owner/Repo.git".into(),
            main_path: folder.to_string_lossy().into_owned(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: t.project_created_ms,
            chief: false,
        })?;
        Ok(())
    })
    .await?;
    Ok((w, target))
}

#[tokio::test]
async fn e4447_app_reads_one_repository_with_its_login_and_no_branch_or_replay() -> TestResult {
    let (w, t) = world().await?;
    let id = new_id();
    let command = pb::Command {
        command_id: id.clone(),
        body: Some(Body::ReadProjectMerges(t.clone())),
    };
    assert!(check_command(1, &command).is_err() && check_command(2, &command).is_ok());
    assert!(w.engine.beside(&command));
    let denied = w.engine.execute_from(command.clone(), &support::cli()).await;
    assert!(matches!(denied.result, Some(Outcome::Error(e)) if e.message == "Use the app."));
    let calls = w.top.join(CALLS);
    assert!(!fs::try_exists(&calls).await?);
    let snapshot = |s: &Store| -> TestResult<_> { Ok((s.projects()?, s.organizations()?, s.git_logins()?)) };
    let before = store(&w, snapshot).await?;
    let reply = w.engine.execute_from(command, &support::app()).await;
    assert_eq!(
        reply.result,
        Some(Outcome::ProjectMerges(pb::ProjectMerges {
            target: Some(t.clone()),
            merges: vec![pb::ProjectMerge {
                number: 8,
                merged_at: MERGED.into()
            }],
            cut: false,
        }))
    );
    let args = format!(
        "pr|list|--repo|Owner/Repo|--state|merged|--search|merged:>=2025-01-01|--limit|{PR_LIST_MAX}|--json|number,url,state,isCrossRepository,mergedAt\n"
    );
    assert_eq!(fs::read_to_string(&calls).await?, args);

    fs::write(w.main(PROJECT).join("page"), "[]").await?;
    let mut other = t.clone();
    other.from_ms -= 1;
    let (first, second) = tokio::join!(
        w.run_with(&id, Body::ReadProjectMerges(t.clone())),
        w.run_with(&id, Body::ReadProjectMerges(other.clone()))
    );
    for (result, target) in [(first, t), (second, other)] {
        assert_eq!(
            result,
            Ok(Outcome::ProjectMerges(pb::ProjectMerges {
                target: Some(target),
                merges: vec![],
                cut: false,
            }))
        );
    }
    assert_eq!(fs::read_to_string(&calls).await?, args.repeat(3));
    assert!(!fs::try_exists(w.top.join("git-bin/git.called")).await?);
    assert_eq!(store(&w, snapshot).await?, before);
    store(&w, move |s| {
        assert!(s.stored_result(&id, 0, 0)?.is_none());
        Ok(())
    })
    .await?;
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4447_cut_precedes_fork_filtering_and_errors_are_private() -> TestResult {
    let (w, t) = world().await?;
    let folder = w.main(PROJECT);
    let page = folder.join("page");
    let forks = Value::Array((1..=PR_LIST_MAX).map(|n| row(n, true)).collect());
    fs::write(&page, forks.to_string()).await?;
    let read = || Body::ReadProjectMerges(t.clone());
    assert!(matches!(w.run(read()).await, Ok(Outcome::ProjectMerges(p)) if p.cut && p.merges.is_empty()));
    for bad in ["private output".into(), json!([row(9, false), row(9, true)]).to_string()] {
        fs::write(&page, bad).await?;
        let Err(error) = w.run(read()).await else {
            return Err("accepted malformed page".into());
        };
        assert_eq!(error.message, GH_FAILED);
    }
    fs::write(folder.join("refuse"), "").await?;
    assert!(matches!(w.run(read()).await, Err(e) if e.message == GH_FAILED));
    assert_eq!(fs::read_to_string(w.top.join(CALLS)).await?.lines().count(), 4);
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4447_wrong_identity_and_invalid_dates_never_reach_the_tool() -> TestResult {
    let (w, t) = world().await?;
    let changes: &[fn(&mut ReadProjectMerges)] = &[
        |p| p.project_id = new_id(),
        |p| p.project_created_ms += 1,
        |p| p.organization_id = new_id(),
        |p| p.organization_created_ms += 1,
        |p| p.git_login_id = new_id(),
        |p| p.git_login_id.clear(),
        |p| p.repo = "owner/repo".into(),
        |p| p.repo = "Owner/Repo --head other".into(),
        |p| p.from_ms = 0,
        |p| p.from_ms = u64::MAX,
    ];
    for change in changes {
        let mut wrong = t.clone();
        change(&mut wrong);
        assert!(w.run(Body::ReadProjectMerges(wrong)).await.is_err());
    }
    let id = t.project_id.clone();
    let project = store(&w, move |s| s.project(&id)?.ok_or_else(|| "missing project".into())).await?;
    for change in [
        ProjectRow {
            organization_id: bastion_store::FIRST_ORGANIZATION_ID.into(),
            ..project.clone()
        },
        ProjectRow {
            kind: pb::ProjectKind::Folder,
            ..project.clone()
        },
        ProjectRow {
            origin_url: "https://example.invalid/Owner/Repo.git".into(),
            ..project.clone()
        },
        ProjectRow { chief: true, ..project },
    ] {
        store(&w, move |s| {
            s.remove_project(&change.project_id)?;
            s.insert_project(&change)?;
            Ok(())
        })
        .await?;
        assert!(w.run(Body::ReadProjectMerges(t.clone())).await.is_err());
    }
    assert!(!fs::try_exists(w.top.join(CALLS)).await?);
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4447_identity_must_still_match_when_the_tool_returns() -> TestResult {
    enum Change {
        Origin,
        Folder,
        Project,
        Login,
        LoginCreation,
    }
    for change in [
        Change::Origin,
        Change::Folder,
        Change::Project,
        Change::Login,
        Change::LoginCreation,
    ] {
        let (w, t) = world().await?;
        let dir = w.main(PROJECT);
        let hold = dir.join("hold");
        fs::write(&hold, "").await?;
        let replace = async {
            tokio::time::timeout(PATIENCE, async {
                while !fs::try_exists(dir.join("waiting")).await? {
                    tokio::task::yield_now().await;
                }
                std::io::Result::Ok(())
            })
            .await??;
            let target = t.clone();
            let changed = store(&w, move |s| {
                let mut project = s.project(&target.project_id)?.ok_or("missing project")?;
                let mut org = s.organization(&target.organization_id)?.ok_or("missing organization")?;
                match change {
                    Change::Origin => {
                        project.origin_url = "https://github.com/Owner/Repo.git".into();
                        s.update_project(&project)?;
                    }
                    Change::Folder | Change::Project => {
                        s.remove_project(&target.project_id)?;
                        if matches!(change, Change::Folder) {
                            project.main_path.push_str("-moved");
                        } else {
                            project.created_ms += 1;
                        }
                        s.insert_project(&project)?;
                    }
                    Change::Login | Change::LoginCreation => {
                        org.git_login_id.clear();
                        s.update_organization(&org)?;
                        if matches!(change, Change::LoginCreation) {
                            let mut login = s.git_login(&target.git_login_id)?.ok_or("missing login")?;
                            s.remove_git_login(&login.git_login_id)?;
                            login.created_ms += 1;
                            s.insert_git_login(&login)?;
                            org.git_login_id = login.git_login_id;
                            s.update_organization(&org)?;
                        }
                    }
                }
                Ok(())
            })
            .await;
            fs::remove_file(hold).await?;
            changed
        };
        let (reply, changed) = tokio::join!(w.run(Body::ReadProjectMerges(t.clone())), replace);
        changed?;
        assert!(reply.is_err());
        assert_eq!(fs::read_to_string(w.top.join(CALLS)).await?.lines().count(), 1);
        w.registry.shutdown().await;
    }
    Ok(())
}
