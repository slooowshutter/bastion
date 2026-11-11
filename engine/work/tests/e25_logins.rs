//! Acceptance tests of card E25: GitHub logins. CONTRACTS-2.md section 7.
//! `gh` is a script: no test talks to GitHub.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use common::tools;
use pitwall_protocol::pb::{ErrorCode, GitLoginState};
use pitwall_work::logins::{check, gitconfig_text, login_env, write_login_folder};

#[test]
fn e25_the_gitconfig_text_is_the_one_of_the_contract() {
    let home = Path::new("/Users/someone");
    let full = gitconfig_text(home, "Ana Lima", "ana@example.com").expect("text");
    assert_eq!(
        full,
        "[include]\n    path = /Users/someone/.gitconfig\n[user]\n    name = \"Ana Lima\"\n    email = \"ana@example.com\"\n[credential \"https://github.com\"]\n    helper =\n    helper = !gh auth git-credential\n"
    );
    let none = gitconfig_text(home, "", "").expect("text");
    assert_eq!(
        none,
        "[include]\n    path = /Users/someone/.gitconfig\n[credential \"https://github.com\"]\n    helper =\n    helper = !gh auth git-credential\n"
    );
    let name_only = gitconfig_text(home, "Ana", "").expect("text");
    assert!(name_only.contains("[user]\n    name = \"Ana\"\n[credential"), "{name_only}");
    // A quote and a backslash are escaped.
    let odd = gitconfig_text(home, r#"A "B" \C"#, "").expect("text");
    assert!(odd.contains(r#"    name = "A \"B\" \\C""#), "{odd}");
    for bad in ["a\nb", "a\rb", "a\u{0}b", "a\tb"] {
        assert_eq!(
            gitconfig_text(home, bad, "").expect_err("a control character").code,
            ErrorCode::InvalidArgument
        );
        assert_eq!(
            gitconfig_text(home, "", bad).expect_err("a control character").code,
            ErrorCode::InvalidArgument
        );
    }
}

#[test]
fn e25_git_reads_the_file_as_the_engine_means_it() {
    // The real git parses the text: the identity of the file wins over the
    // one of the included file, and the helper list starts empty.
    let dir = tempfile::tempdir().expect("temp dir");
    let home = dir.path().join("home");
    std::fs::create_dir_all(&home).expect("home");
    std::fs::write(home.join(".gitconfig"), "[user]\n    name = From Home\n    email = home@example.com\n[alias]\n    st = status\n[credential \"https://github.com\"]\n    helper = osxkeychain\n").expect("write");
    let folder = dir.path().join("gh/login-1");
    write_login_folder(
        &folder,
        &gitconfig_text(&home, r#"Ana "the lead""#, "ana@example.com").expect("text"),
    )
    .expect("write");
    let get = |args: &[&str]| {
        let output = std::process::Command::new("git")
            .args(args)
            .current_dir(dir.path())
            .env("GIT_CONFIG_GLOBAL", folder.join("gitconfig"))
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .output()
            .expect("git");
        String::from_utf8_lossy(&output.stdout).to_string()
    };
    assert_eq!(get(&["config", "--global", "--includes", "user.name"]).trim(), r#"Ana "the lead""#);
    assert_eq!(get(&["config", "--global", "--includes", "user.email"]).trim(), "ana@example.com");
    assert_eq!(
        get(&["config", "--global", "--includes", "alias.st"]).trim(),
        "status",
        "the settings of the person are still there"
    );
    let helpers = get(&[
        "config",
        "--global",
        "--includes",
        "--get-all",
        "credential.https://github.com.helper",
    ]);
    assert_eq!(
        helpers.lines().collect::<Vec<_>>(),
        ["osxkeychain", "", "!gh auth git-credential"],
        "the empty line clears the helpers before it"
    );
}

#[test]
fn e25_the_folder_of_a_login_is_private() {
    let dir = tempfile::tempdir().expect("temp dir");
    let folder = dir.path().join("state/gh/login-1");
    std::fs::create_dir_all(&folder).expect("folder");
    std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o755)).expect("mode");
    write_login_folder(&folder, "first\n").expect("write");
    write_login_folder(&folder, "second\n").expect("write again");
    let mode = |path: &Path| std::fs::metadata(path).expect("there").permissions().mode() & 0o777;
    assert_eq!(mode(&folder), 0o700);
    assert_eq!(mode(&folder.join("gitconfig")), 0o600);
    assert_eq!(std::fs::read_to_string(folder.join("gitconfig")).expect("read"), "second\n");
    assert_eq!(std::fs::read_dir(&folder).expect("list").count(), 1, "no temp file stays");
    assert_eq!(
        login_env(&folder),
        [
            ("GH_CONFIG_DIR".to_string(), folder.to_str().expect("utf-8").to_string()),
            (
                "GIT_CONFIG_GLOBAL".to_string(),
                folder.join("gitconfig").to_str().expect("utf-8").to_string()
            )
        ]
    );
}

#[tokio::test]
async fn e25_gh_says_if_the_login_works() {
    let dir = tempfile::tempdir().expect("temp dir");
    let folder = dir.path().join("login");
    write_login_folder(&folder, "").expect("write");
    // The script checks that it got the folder of the login and the right question.
    let script = format!(
        r#"[ "$GH_CONFIG_DIR" = "{folder}" ] || {{ echo "wrong GH_CONFIG_DIR: $GH_CONFIG_DIR" >&2; exit 9; }}
[ "$*" = "auth status --hostname github.com" ] || {{ echo "wrong arguments: $*" >&2; exit 9; }}
if [ -f "$GH_CONFIG_DIR/hosts.yml" ]; then
  echo "github.com"
  echo "  ✓ Logged in to github.com account ana-lima (keyring)"
  echo "  - Active account: true"
  exit 0
fi
echo "You are not logged into any GitHub hosts. To log in, run: gh auth login" >&2
exit 1"#,
        folder = folder.display()
    );
    let tools = tools(dir.path(), &script);
    assert_eq!(
        check(&tools, &folder).await.expect("asked"),
        (GitLoginState::LoggedOut, String::new())
    );
    std::fs::write(folder.join("hosts.yml"), "x").expect("the login");
    assert_eq!(
        check(&tools, &folder).await.expect("asked"),
        (GitLoginState::LoggedIn, "ana-lima".to_string())
    );

    // Older versions of gh print the same line on stderr.
    let old = common::tools(
        dir.path(),
        "echo '  ✓ Logged in to github.com account old-style (/x/hosts.yml)' >&2; exit 0",
    );
    assert_eq!(
        check(&old, &folder).await.expect("asked"),
        (GitLoginState::LoggedIn, "old-style".to_string())
    );
    // A gh that cannot run at all is an error, not "logged out".
    let mut missing = old.clone();
    missing.gh = dir.path().join("no-such-gh");
    assert_eq!(check(&missing, &folder).await.expect_err("no gh").code, ErrorCode::ToolFailed);
}
