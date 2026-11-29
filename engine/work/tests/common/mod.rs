//! Shared by the acceptance tests of the crate: temp repositories made with
//! the real `git`, and a script in the place of `gh`.
#![allow(dead_code)]

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;

use bastion_work::tools::Tools;

/// An environment for git that reads no setting of the person who runs the
/// tests, and that can commit.
pub fn git_env() -> Vec<(String, String)> {
    [
        ("GIT_CONFIG_GLOBAL", "/dev/null"),
        ("GIT_CONFIG_NOSYSTEM", "1"),
        ("GIT_AUTHOR_NAME", "Test"),
        ("GIT_AUTHOR_EMAIL", "test@example.com"),
        ("GIT_COMMITTER_NAME", "Test"),
        ("GIT_COMMITTER_EMAIL", "test@example.com"),
    ]
    .into_iter()
    .map(|(key, value)| (key.to_string(), value.to_string()))
    .collect()
}

/// Runs git in `folder` and gives what it printed. Panics when it fails.
pub fn git(folder: &Path, args: &[&str]) -> String {
    let output = Command::new("git")
        .args(args)
        .current_dir(folder)
        .envs(git_env())
        .output()
        .expect("git runs");
    assert!(
        output.status.success(),
        "git {args:?} in {}: {}",
        folder.display(),
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8_lossy(&output.stdout).to_string()
}

pub fn write(path: &Path, text: &str) {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).expect("folders");
    }
    std::fs::write(path, text).expect("write");
}

/// A repository on the branch `main` with one commit that holds `README.md`.
pub fn repo(folder: &Path) {
    std::fs::create_dir_all(folder).expect("folder");
    git(folder, &["init", "-q", "-b", "main"]);
    write(&folder.join("README.md"), "# test\n");
    git(folder, &["add", "README.md"]);
    git(folder, &["commit", "-q", "-m", "first"]);
}

/// A bare repository at `origin` that `main` pushes to as `origin`.
pub fn with_origin(main: &Path, origin: &Path) {
    std::fs::create_dir_all(origin).expect("folder");
    git(origin, &["init", "-q", "--bare", "-b", "main"]);
    git(main, &["remote", "add", "origin", origin.to_str().expect("utf-8")]);
    git(main, &["push", "-q", "-u", "origin", "main"]);
}

/// The real `git` and a shell script in the place of `gh`. The script gets
/// the arguments of `gh` and runs in the folder where the engine starts it.
pub fn tools(folder: &Path, gh_script: &str) -> Tools {
    let gh = folder.join("fake-gh");
    std::fs::write(&gh, format!("#!/bin/sh\n{gh_script}\n")).expect("script");
    std::fs::set_permissions(&gh, std::fs::Permissions::from_mode(0o755)).expect("mode");
    let git = ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
        .iter()
        .map(PathBuf::from)
        .find(|path| path.is_file())
        .expect("git is installed");
    Tools { git, gh }
}

/// A stand-in for the engine's git in `folder` (card E66c), for a listing
/// that waits: it runs the real git `real`, and before an `ls-files` it
/// waits while the file `hold` of `folder` is there (it writes `held`
/// meanwhile), then sleeps the seconds that the file `sleep` holds. The
/// engine's runner kills its group at its time limit, the wait with it.
pub fn stand_in_git(folder: &Path, real: &Path) -> PathBuf {
    std::fs::create_dir_all(folder).expect("folder");
    let program = folder.join("git");
    let here = folder.to_string_lossy();
    let script = format!(
        "#!/bin/sh\nfor arg in \"$@\"; do\n  if [ \"$arg\" = ls-files ]; then\n    while [ -e '{here}/hold' ]; do : > '{here}/held'; /bin/sleep 0.05; done\n    if [ -s '{here}/sleep' ]; then /bin/sleep \"$(/bin/cat '{here}/sleep')\"; fi\n    break\n  fi\ndone\nexec '{real}' \"$@\"\n",
        real = real.display()
    );
    std::fs::write(&program, script).expect("script");
    std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).expect("mode");
    program
}

/// What the tests of the three ways to add a project share: a store in
/// memory, a root, a home folder and a projects folder under one temp folder.
pub struct World {
    pub dir: tempfile::TempDir,
    pub top: PathBuf,
    pub context: bastion_work::add_open::AddContext,
    pub projects: PathBuf,
}

pub fn world(gh_script: &str) -> World {
    let dir = tempfile::tempdir().expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let (root, home, projects) = (top.join("root"), top.join("home"), top.join("home/Code"));
    for folder in [&root, &home] {
        std::fs::create_dir_all(folder).expect("folder");
    }
    let store = bastion_store::Store::open_in_memory(1_000).expect("store");
    let context = bastion_work::add_open::AddContext {
        store: std::sync::Arc::new(std::sync::Mutex::new(store)),
        tools: tools(&top, gh_script),
        root,
        home,
        documents_synced: false,
        desktop_synced: false,
        now_ms: 5_000,
    };
    World {
        dir,
        top,
        context,
        projects,
    }
}

pub mod acp_world;
pub mod archive_world;
pub mod claude_world;
pub mod codex_world;
pub mod engine_world;
pub mod move_world;
