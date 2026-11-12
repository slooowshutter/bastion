//! Acceptance tests of card E25: GitHub logins. CONTRACTS-2.md section 7.
//! `gh` is a script: no test talks to GitHub.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use common::tools;
use pitwall_protocol::pb::{ErrorCode, GitLoginState};
use pitwall_work::logins::{check, gitconfig_text, login_env, make_login_folder, write_gitconfig};

const INCLUDES: &str = "[include]\n    path = /Users/someone/.config/git/config\n[include]\n    path = /Users/someone/.gitconfig\n";

#[test]
fn e25_the_gitconfig_text_is_the_one_of_the_contract() {
    let home = Path::new("/Users/someone");
    let gh = Path::new("/opt/homebrew/bin/gh");
    let full = gitconfig_text(home, "Ana Lima", "ana@example.com", Some(gh)).expect("text");
    assert_eq!(
        full,
        format!(
            "{INCLUDES}[user]\n    name = \"Ana Lima\"\n    email = \"ana@example.com\"\n[credential \"https://github.com\"]\n    helper =\n    helper = !/opt/homebrew/bin/gh auth git-credential\n"
        )
    );
    // No login: no credential block. No identity: no user block.
    assert_eq!(gitconfig_text(home, "", "", None).expect("text"), INCLUDES);
    let name_only = gitconfig_text(home, "Ana", "", None).expect("text");
    assert_eq!(name_only, format!("{INCLUDES}[user]\n    name = \"Ana\"\n"));
    let email_only = gitconfig_text(home, "", "ana@example.com", Some(gh)).expect("text");
    assert!(
        email_only.contains("[user]\n    email = \"ana@example.com\"\n[credential"),
        "{email_only}"
    );
    // A quote and a backslash are escaped.
    let odd = gitconfig_text(home, r#"A "B" \C"#, "", None).expect("text");
    assert!(odd.contains(r#"    name = "A \"B\" \\C""#), "{odd}");
    for bad in ["a\nb", "a\rb", "a\u{0}b", "a\tb", "a\u{7f}"] {
        assert_eq!(
            gitconfig_text(home, bad, "", None).expect_err("a control character").code,
            ErrorCode::InvalidArgument
        );
        assert_eq!(
            gitconfig_text(home, "", bad, None).expect_err("a control character").code,
            ErrorCode::InvalidArgument
        );
    }
}

#[test]
fn e25_git_reads_the_file_as_the_engine_means_it() {
    // The real git parses the text: the identity of the file wins over the
    // one of the included files, both files of the host user are read, and
    // the helper list starts empty. The home folder has a space in its name.
    let dir = tempfile::tempdir().expect("temp dir");
    let home = dir.path().join("home of ana");
    std::fs::create_dir_all(home.join(".config/git")).expect("home");
    std::fs::write(home.join(".gitconfig"), "[user]\n    name = From Home\n    email = home@example.com\n[alias]\n    st = status\n[credential \"https://github.com\"]\n    helper = osxkeychain\n").expect("write");
    std::fs::write(home.join(".config/git/config"), "[alias]\n    xdg = log\n").expect("write");
    let file = dir.path().join("state/gitconfig/org-1");
    let gh = dir.path().join("bin/gh");
    write_gitconfig(
        &file,
        &gitconfig_text(&home, r#"Ana "the lead""#, "ana@example.com", Some(&gh)).expect("text"),
    )
    .expect("write");
    let get = |args: &[&str]| {
        let output = std::process::Command::new("git")
            .args(args)
            .current_dir(dir.path())
            .env("GIT_CONFIG_GLOBAL", &file)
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
    assert_eq!(
        get(&["config", "--global", "--includes", "alias.xdg"]).trim(),
        "log",
        "also the ones of ~/.config/git/config"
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
        ["osxkeychain", "", &format!("!{} auth git-credential", gh.display())],
        "the empty line clears the helpers before it"
    );
}

#[test]
fn e25_the_files_are_private() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mode = |path: &Path| std::fs::metadata(path).expect("there").permissions().mode() & 0o777;
    let folder = dir.path().join("state/gh/login-1");
    std::fs::create_dir_all(&folder).expect("folder");
    std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o755)).expect("mode");
    std::fs::write(folder.join("hosts.yml"), "kept").expect("a file of gh");
    make_login_folder(&folder).expect("make");
    assert_eq!(mode(&folder), 0o700);
    assert_eq!(
        std::fs::read_to_string(folder.join("hosts.yml")).expect("read"),
        "kept",
        "nothing in the folder is touched"
    );
    make_login_folder(&dir.path().join("state/gh/login-2")).expect("a new one");
    assert_eq!(mode(&dir.path().join("state/gh/login-2")), 0o700);
    assert_eq!(
        login_env(&folder),
        [("GH_CONFIG_DIR".to_string(), folder.to_str().expect("utf-8").to_string())]
    );

    let file = dir.path().join("state/gitconfig/org-1");
    write_gitconfig(&file, "first\n").expect("write");
    write_gitconfig(&file, "second\n").expect("write again");
    assert_eq!(mode(&file), 0o600);
    assert_eq!(mode(file.parent().expect("folder")), 0o700);
    assert_eq!(std::fs::read_to_string(&file).expect("read"), "second\n");
    assert_eq!(
        std::fs::read_dir(file.parent().expect("folder")).expect("list").count(),
        1,
        "no temp file stays"
    );
}

#[tokio::test]
async fn e25_gh_says_if_the_login_works() {
    let dir = tempfile::tempdir().expect("temp dir");
    let folder = dir.path().join("login");
    make_login_folder(&folder).expect("make");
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
