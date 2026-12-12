//! Acceptance tests of card E22: the project file `bastion.json`.
//! CONTRACTS-2.md sections 3.1, 3.2 and 4.

mod common;

use bastion_core::limits::PROJECT_FILE_MAX_BYTES;
use bastion_protocol::pb::{ErrorCode, ProjectSettings};
use bastion_work::project_file::{FileState, PROJECT_FILE, check_branch_name, check_settings, defaults, read, write as write_file};
use common::write;

fn settings() -> ProjectSettings {
    ProjectSettings {
        base_branch: "develop".into(),
        copy_list: vec![".env*".into(), "config/local.json".into()],
        shared_folders: vec!["data".into()],
        setup_command: "npm install".into(),
        rebuildable: vec!["dist".into()],
    }
}

#[test]
fn e22_the_defaults_of_a_project() {
    let d = defaults("trunk");
    assert_eq!(d.base_branch, "trunk");
    assert_eq!(d.copy_list, [".env*"]);
    assert!(d.shared_folders.is_empty() && d.rebuildable.is_empty() && d.setup_command.is_empty());
}

#[test]
fn e22_the_file_is_written_exactly_as_the_contract_shows() {
    let dir = tempfile::tempdir().expect("temp dir");
    write_file(dir.path(), &settings()).expect("write");
    let expected = "{\n  \"version\": 1,\n  \"baseBranch\": \"develop\",\n  \"copyList\": [\n    \".env*\",\n    \"config/local.json\"\n  ],\n  \"sharedFolders\": [\n    \"data\"\n  ],\n  \"setupCommand\": \"npm install\",\n  \"rebuildable\": [\n    \"dist\"\n  ]\n}\n";
    assert_eq!(std::fs::read_to_string(dir.path().join(PROJECT_FILE)).expect("read"), expected);
    assert_eq!(read(dir.path()), FileState::Good(settings()));
    let names: Vec<_> = std::fs::read_dir(dir.path())
        .expect("list")
        .flatten()
        .map(|e| e.file_name())
        .collect();
    assert_eq!(names.len(), 1, "no temp file stays: {names:?}");
}

#[test]
fn e22_a_missing_key_has_its_default_and_no_file_is_missing() {
    let dir = tempfile::tempdir().expect("temp dir");
    assert_eq!(read(dir.path()), FileState::Missing);
    write(&dir.path().join(PROJECT_FILE), "{}");
    assert_eq!(read(dir.path()), FileState::Good(defaults("")));
    write(
        &dir.path().join(PROJECT_FILE),
        r#"{"version": 1, "sharedFolders": ["data"], "copyList": []}"#,
    );
    let expected = ProjectSettings {
        shared_folders: vec!["data".into()],
        copy_list: vec![],
        ..defaults("")
    };
    assert_eq!(
        read(dir.path()),
        FileState::Good(expected),
        "an empty list in the file is an empty list, not the default"
    );
}

#[test]
fn e22_a_key_that_the_engine_does_not_know_stays() {
    let dir = tempfile::tempdir().expect("temp dir");
    write(
        &dir.path().join(PROJECT_FILE),
        r#"{"team": {"lead": "ana"}, "baseBranch": "main", "notes": "keep me", "version": 1}"#,
    );
    write_file(dir.path(), &settings()).expect("write");
    let text = std::fs::read_to_string(dir.path().join(PROJECT_FILE)).expect("read");
    let value: serde_json::Value = serde_json::from_str(&text).expect("JSON");
    assert_eq!(value["team"]["lead"], "ana");
    assert_eq!(value["notes"], "keep me");
    assert_eq!(value["baseBranch"], "develop");
    // The known keys first, in the order of the contract, then the others in the order of their names.
    let order: Vec<usize> = [
        "\"version\"",
        "\"baseBranch\"",
        "\"copyList\"",
        "\"sharedFolders\"",
        "\"setupCommand\"",
        "\"rebuildable\"",
        "\"notes\"",
        "\"team\"",
    ]
    .iter()
    .map(|key| text.find(key).unwrap_or_else(|| panic!("{key} is missing in {text}")))
    .collect();
    assert!(order.windows(2).all(|pair| pair[0] < pair[1]), "{text}");
    assert_eq!(read(dir.path()), FileState::Good(settings()));
}

#[test]
fn e22_a_file_that_cannot_be_read_is_broken_with_a_reason() {
    let dir = tempfile::tempdir().expect("temp dir");
    let file = dir.path().join(PROJECT_FILE);
    let cases = [
        ("{ not json", "not JSON"),
        ("[1, 2]", "not an object"),
        (r#"{"copyList": ".env"}"#, "a wrong type"),
        (r#"{"copyList": [1]}"#, "a wrong type in a list"),
        (r#"{"setupCommand": 5}"#, "a wrong type"),
        (r#"{"version": 2}"#, "a newer version"),
        (r#"{"copyList": ["../outside"]}"#, "a path that leaves the folder"),
        (r#"{"sharedFolders": ["/abs"]}"#, "an absolute path"),
        (r#"{"sharedFolders": ["a/.git/hooks"]}"#, "a path into .git"),
        (
            r#"{"baseBranch": "--upload-pack=touch /tmp/x"}"#,
            "a branch name that git would read as an option",
        ),
        (r#"{"baseBranch": "my branch"}"#, "a branch name with a space"),
    ];
    for (text, why) in cases {
        write(&file, text);
        match read(dir.path()) {
            FileState::Broken(reason) => {
                assert!(
                    !reason.is_empty() && !reason.contains('\n'),
                    "{why}: the reason is one line: {reason:?}"
                );
            }
            other => panic!("{why}: {text} gave {other:?}"),
        }
    }
    let big = format!("{{\"notes\": \"{}\"}}", "x".repeat(PROJECT_FILE_MAX_BYTES as usize));
    write(&file, &big);
    assert!(matches!(read(dir.path()), FileState::Broken(_)), "a file over the size limit");
    // A broken file is never written over: it can be a merge that the owner
    // must finish, or the file of a newer build.
    for broken in [
        "[1, 2]",
        "<<<<<<< HEAD\n{}\n=======\n{}\n>>>>>>> other\n",
        r#"{"version": 2, "future": true}"#,
    ] {
        write(&file, broken);
        let error = write_file(dir.path(), &settings()).expect_err("a write over a broken file");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert_eq!(std::fs::read_to_string(&file).expect("read"), broken, "the broken file was changed");
    }
}

#[test]
fn e22_the_paths_of_the_settings_follow_the_rule() {
    check_settings(&settings()).expect("good settings");
    check_settings(&ProjectSettings::default()).expect("empty settings");
    let good = ["a", ".env*", "a/b/c", "naïve/日本", "a b", "..a", "a..b", ".gitignore", "a.git"];
    let bad = [
        "",
        "/a",
        "a/",
        "a//b",
        "../a",
        "a/../b",
        "./a",
        "a/./b",
        "a\nb",
        "a\u{7}",
        ".git",
        ".git/config",
        "a/.git/b",
    ];
    for path in good {
        check_settings(&ProjectSettings {
            copy_list: vec![path.into()],
            ..Default::default()
        })
        .unwrap_or_else(|e| panic!("{path:?} is fine: {e}"));
    }
    for path in bad {
        for which in 0..3 {
            let mut s = ProjectSettings::default();
            match which {
                0 => s.copy_list = vec![path.into()],
                1 => s.shared_folders = vec![path.into()],
                _ => s.rebuildable = vec![path.into()],
            }
            let error = check_settings(&s).expect_err(path);
            assert_eq!(error.code, ErrorCode::InvalidArgument, "{path:?}");
        }
    }
    let long = "a".repeat(256);
    assert!(
        check_settings(&ProjectSettings {
            copy_list: vec![long],
            ..Default::default()
        })
        .is_err(),
        "over 255 bytes"
    );
    assert!(
        check_settings(&ProjectSettings {
            setup_command: "a\nb".into(),
            ..Default::default()
        })
        .is_err()
    );
    assert!(
        check_settings(&ProjectSettings {
            base_branch: "a\tb".into(),
            ..Default::default()
        })
        .is_err()
    );
}

/// Found by the checker of P2.0: `git fetch origin "--upload-pack=<command>"`
/// runs the command. A branch name comes from `bastion.json`, which anyone
/// with the repository can write.
#[test]
fn e22_a_branch_name_can_never_be_an_option_of_git() {
    for good in [
        "main",
        "develop",
        "marc/caracas-2",
        "release/1.2.x",
        "naïve",
        "a.b_c-d",
        &"b".repeat(255),
    ] {
        check_branch_name(good).unwrap_or_else(|e| panic!("{good:?} is a fine branch name: {e}"));
    }
    let long = "b".repeat(256);
    for bad in [
        "",
        "-x",
        "--upload-pack=touch x",
        "a b",
        "a..b",
        "a~1",
        "a^",
        "a:b",
        "a?",
        "a*",
        "a[b",
        "a\\b",
        "a\nb",
        "a\u{7f}",
        long.as_str(),
    ] {
        let error = check_branch_name(bad).expect_err(bad);
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{bad:?}");
    }
    check_settings(&ProjectSettings {
        base_branch: String::new(),
        ..Default::default()
    })
    .expect("an empty base branch means the branch of HEAD");
    assert!(
        check_settings(&ProjectSettings {
            base_branch: "-x".into(),
            ..Default::default()
        })
        .is_err()
    );
}

#[test]
fn bug_a_project_file_that_is_a_link_to_a_pipe_hangs_read() {
    let dir = tempfile::tempdir().expect("temp dir");
    let pipe = dir.path().join("pipe");
    assert!(std::process::Command::new("mkfifo").arg(&pipe).status().expect("mkfifo").success());
    std::os::unix::fs::symlink(&pipe, dir.path().join(PROJECT_FILE)).expect("link");
    let (sender, receiver) = std::sync::mpsc::channel();
    let folder = dir.path().to_path_buf();
    std::thread::spawn(move || {
        let _ = sender.send(read(&folder));
    });
    let state = receiver
        .recv_timeout(std::time::Duration::from_secs(5))
        .expect("read must come back at once");
    assert!(matches!(state, FileState::Broken(_)), "{state:?}");

    let other = tempfile::tempdir().expect("temp dir");
    write_file(other.path(), &settings()).expect("write");
    std::fs::rename(other.path().join(PROJECT_FILE), other.path().join("real.json")).expect("move");
    std::os::unix::fs::symlink("real.json", other.path().join(PROJECT_FILE)).expect("link");
    assert_eq!(read(other.path()), FileState::Good(settings()));
}
