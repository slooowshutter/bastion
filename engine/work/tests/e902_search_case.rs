//! Acceptance tests of card E902: `search_files` folds the case of letters
//! outside ASCII in a project of kind `GIT` (CONTRACTS-9.md 1.1.5, decision
//! 5), with the real `git`.

mod common;

use std::path::{Path, PathBuf};

use bastion_protocol::pb;
use bastion_store::ProjectRow;
use bastion_work::search::search_files;
use bastion_work::tools::Tools;
use common::{git, git_env, repo, write};

struct World {
    _dir: tempfile::TempDir,
    tools: Tools,
    ws: PathBuf,
    project: ProjectRow,
}

impl World {
    fn new() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let ws = top.join("w");
        repo(&ws);
        write(&ws.join("a.txt"), "élan\nÉLAN\nplain Elan\n");
        git(&ws, &["add", "a.txt"]);
        git(&ws, &["commit", "-q", "-m", "files"]);
        write(&ws.join(".git/info/exclude"), ".context/\n");
        let project = ProjectRow {
            project_id: "22222222-2222-4222-8222-222222222222".into(),
            name: "app".into(),
            organization_id: "00000000-0000-4000-8000-000000000001".into(),
            kind: pb::ProjectKind::Git,
            origin_url: String::new(),
            main_path: path_text(&ws),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                copy_list: Vec::new(),
                shared_folders: Vec::new(),
                setup_command: String::new(),
                rebuildable: Vec::new(),
            },
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        };
        World {
            tools: common::tools(&top, "exit 1"),
            project,
            _dir: dir,
            ws,
        }
    }

    async fn found(&self, env: &[(String, String)], query: &str) -> pb::SearchResults {
        search_files(&self.tools, &self.ws, &self.project, env, query)
            .await
            .expect("search")
    }
}

/// The environment of the project: the runner's `LANG` may be UTF-8, which
/// would make git fold without the engine's `LC_CTYPE`; `LANG=C` leaves
/// only that one to do it.
fn c_env() -> Vec<(String, String)> {
    let mut env = git_env();
    env.push(("LANG".into(), "C".into()));
    env
}

/// `tools::command` keeps the environment of the runner, and a runner may
/// set `LC_ALL` or `LC_CTYPE` (SSH and terminal sessions do), which would
/// make git fold without the engine's own `LC_CTYPE`. The test runs again
/// as a child of its own binary, with both removed; returns true in the
/// parent, which has then only to return. Not `remove_var`: that is unsafe
/// beside the threads of the test runner.
fn run_in_clean_child(test: &str) -> bool {
    const MARK: &str = "E902_CLEAN_CHILD";
    if std::env::var_os(MARK).is_some() {
        return false;
    }
    let exe = std::env::current_exe().expect("this test binary");
    let done = std::process::Command::new(exe)
        .args(["--exact", test, "--test-threads=1"])
        .env_remove("LC_ALL")
        .env_remove("LC_CTYPE")
        .env(MARK, "1")
        .output()
        .expect("the test child starts");
    let said = String::from_utf8_lossy(&done.stdout);
    // A filter that matches nothing also ends well: the child must have run
    // the test.
    assert!(done.status.success() && said.contains("1 passed"), "the test child failed: {said}");
    true
}

fn path_text(path: &Path) -> String {
    path.to_str().expect("utf-8").to_string()
}

/// The line numbers and the ranges of the one file of a result.
fn hits(results: &pb::SearchResults) -> Vec<(u32, Vec<(u32, u32)>)> {
    results
        .files
        .iter()
        .flat_map(|file| &file.lines)
        .map(|line| (line.line, line.ranges.iter().map(|r| (r.start, r.end)).collect()))
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e902_a_lowercase_search_finds_the_capital_and_the_other_way() {
    if run_in_clean_child("e902_a_lowercase_search_finds_the_capital_and_the_other_way") {
        return;
    }
    let w = World::new();
    let env = c_env();
    // é and É are two bytes each: the range of "élan" is 5 bytes.
    assert_eq!(hits(&w.found(&env, "élan").await), [(1, vec![(0, 5)]), (2, vec![(0, 5)])]);
    assert_eq!(hits(&w.found(&env, "ÉLAN").await), [(1, vec![(0, 5)]), (2, vec![(0, 5)])]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e902_one_capital_letter_finds_both_lines() {
    if run_in_clean_child("e902_one_capital_letter_finds_both_lines") {
        return;
    }
    let w = World::new();
    let found = w.found(&c_env(), "Él").await;
    assert_eq!(hits(&found), [(1, vec![(0, 3)]), (2, vec![(0, 3)])]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e902_an_ascii_search_is_as_before() {
    if run_in_clean_child("e902_an_ascii_search_is_as_before") {
        return;
    }
    let w = World::new();
    let found = w.found(&c_env(), "elan").await;
    assert_eq!(hits(&found), [(3, vec![(6, 10)])]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e902_an_environment_with_lc_all_c_keeps_it() {
    if run_in_clean_child("e902_an_environment_with_lc_all_c_keeps_it") {
        return;
    }
    let w = World::new();
    let mut env = c_env();
    env.push(("LC_ALL".into(), "C".into()));
    // A query holds two characters at least, so "Él" stands for "É". In the C
    // locale git folds ASCII only: it finds "ÉL" and loses "él" that rule
    // 1.1.5 would give. The project asked for that locale.
    let found = w.found(&env, "Él").await;
    assert_eq!(hits(&found), [(2, vec![(0, 3)])]);
}
