//! Fix wave "work", item 1: a list that git prints is read whole, also when
//! it is longer than the `TOOL_OUTPUT_MAX_BYTES` that `tools::run` keeps.

mod common;

use std::io::Write;
use std::process::{Command, Stdio};

use common::{git, git_env, repo};
use pitwall_core::limits::TOOL_OUTPUT_MAX_BYTES;
use pitwall_work::checkpoint::remove_refs;

const WS: &str = "11111111-1111-4111-8111-111111111111";
const OTHER: &str = "22222222-2222-4222-8222-222222222222";

/// Runs `git` in `folder` with `input` on its standard input.
fn git_fed(folder: &std::path::Path, args: &[&str], input: &[u8]) {
    let mut child = Command::new("git")
        .args(args)
        .current_dir(folder)
        .envs(git_env())
        .stdin(Stdio::piped())
        .spawn()
        .expect("git runs");
    child.stdin.take().expect("stdin").write_all(input).expect("input");
    assert!(child.wait().expect("git ends").success(), "git {args:?}");
}

#[tokio::test]
async fn fix_work_every_checkpoint_ref_goes_also_past_the_output_limit() {
    let dir = tempfile::tempdir().expect("temp dir");
    let main = dir.path().join("main");
    repo(&main);
    let head = git(&main, &["rev-parse", "HEAD"]).trim().to_string();
    let mut input = String::new();
    let mut n = 0;
    while input.len() <= 2 * TOOL_OUTPUT_MAX_BYTES {
        n += 1;
        input.push_str(&format!("create refs/pitwall/cp/{WS}/{n} {head}\n"));
    }
    input.push_str(&format!("create refs/pitwall/cp/{OTHER}/1 {head}\n"));
    git_fed(&main, &["update-ref", "--stdin"], input.as_bytes());

    let tools = common::tools(dir.path(), "exit 1");
    remove_refs(&tools, &main, &git_env(), WS).await.expect("removed");

    let left = git(&main, &["for-each-ref", "--format=%(refname)", "refs/pitwall/cp/"]);
    assert_eq!(left.trim(), format!("refs/pitwall/cp/{OTHER}/1"), "{n} refs were made");
}

#[tokio::test]
async fn fix_work_every_tracked_path_is_listed_also_past_the_output_limit() {
    let dir = tempfile::tempdir().expect("temp dir");
    let main = dir.path().join("main");
    repo(&main);
    let blob = git(&main, &["hash-object", "-w", "--stdin"]).trim().to_string();
    let (mut input, mut listed, mut n) = (String::new(), 0, 0);
    while listed <= 2 * TOOL_OUTPUT_MAX_BYTES {
        n += 1;
        let path = format!("src/a-long-folder-name/file-{n:05}.txt");
        listed += path.len() + 1;
        input.push_str(&format!("100644 {blob}\t{path}\n"));
    }
    git_fed(&main, &["update-index", "--index-info"], input.as_bytes());

    let tools = common::tools(dir.path(), "exit 1");
    let tracked = pitwall_work::git::tracked(&tools, &main, &git_env()).await.expect("tracked");
    assert_eq!(tracked.len(), n + 1, "README.md and every file");
    assert!(tracked.contains("README.md"));
    assert!(tracked.contains("src/a-long-folder-name/file-00001.txt"));
}
