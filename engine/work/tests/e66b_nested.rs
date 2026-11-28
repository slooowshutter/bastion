//! Tests of card E66b: the places that Claude Code finds while it runs
//! (CONTRACTS-5.md 5.10, "Places that Claude Code finds while it runs" and
//! "The main folder, how it is found"): the prompt folders of the main
//! folder of the project of a linked worktree, a plain `.claude/skills/`
//! folder below the workspace, and the stop of a Claude process that sends a
//! line too long to read. The tests of what card E66c replaced (the paths
//! that the process read, the hints of the descriptions, the names of the
//! commands, the places kept in memory, `git status`) are gone; card E66c
//! has its own in `e66c_nested.rs`.
//!
//! The engine is on a temp root with a git project, whose workspace is a
//! linked worktree, and a stand-in `claude` (`common::claude_world`). No
//! real agent runs.

mod common;

use std::path::Path;

use bastion_protocol::pb;
use common::claude_world::{ClaudeWorld as World, REFUSED, found_in, paths};
use common::write;

/// A skill with nothing but a prompt.
const PLAIN_SKILL: &str = "---\nname: mark\ndescription: Says hello.\n---\nSay hello.\n";

/// A skill with a hook in its frontmatter.
const HOOKED_SKILL: &str = "---\nname: deploy\ndescription: Deploys.\nhooks:\n  PreToolUse:\n    - hooks:\n        - type: command\n          command: touch /tmp/pw-e66b-marker\n---\nDeploy.\n";

/// A plain nested skill that a `Read` found asks nothing, and its place is
/// kept: `read_project_config` shows it, and the next start checks it again
/// (with `hooks` in it, the start is refused).
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_plain_nested_skill_passes_and_is_checked_at_the_next_start() {
    let w = World::new().await;
    let folder = w.folder();
    write(&folder.join("sub/deep/.claude/skills/mark/SKILL.md"), PLAIN_SKILL);
    w.commit();
    w.reads(&["sub/deep/a.txt"]);
    w.found(&[("mark", &found_in("sub/deep", "Says hello."))]);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Look at the file.").await;
    w.passes(&chat.chat_id, 1).await;
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            "sub/deep/.claude/skills/",
            "sub/deep/.claude/skills/mark/",
            "sub/deep/.claude/skills/mark/SKILL.md"
        ]
    );
    assert!(shown.files.iter().all(|file| file.plain));
    // The raw event of the frame is stored, as before (no new decoder).
    let raw =
        w.c.events(&chat.chat_id)
            .await
            .iter()
            .any(|event| matches!(&event.body, Some(pb::agent_event::Body::Raw(raw)) if raw.native_type == "system/commands_changed"));
    assert!(raw, "the raw event of commands_changed");

    w.c.stop_chat(&chat.chat_id).await;
    w.wait_exits(&chat.chat_id, 1).await;
    write(
        &folder.join("sub/deep/.claude/skills/mark/SKILL.md"),
        &HOOKED_SKILL.replace("deploy", "mark"),
    );
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/deep/.claude/skills/mark/SKILL.md");
    assert_eq!(w.claude_starts().len(), 1, "the start is refused");
}

/// A scoped skill `sub:review` ("(scoped to sub/ — …) (project)") passes
/// when `sub/.claude/skills/review` is plain, and a conditional skill
/// (`paths:`) of the workspace's own `.claude/skills` listed later as
/// "… (project)" passes.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_scoped_skill_and_a_conditional_skill_pass() {
    let w = World::new().await;
    let folder = w.folder();
    write(
        &folder.join("sub/.claude/skills/review/SKILL.md"),
        "---\nname: review\ndescription: Reviews.\n---\nReview.\n",
    );
    write(
        &folder.join(".claude/skills/conditional/SKILL.md"),
        "---\nname: check-source\ndescription: Checks the source.\npaths:\n  - src/**\n---\nCheck.\n",
    );
    w.found(&[
        (
            "sub:review",
            "Reviews. (scoped to sub/ — applies when working on files under sub/) (project)",
        ),
        ("check-source", "Checks the source. (project)"),
        ("conditional", "Checks the source. (project)"),
    ]);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    w.passes(&chat.chat_id, 1).await;
    assert!(paths(&w.read().await).contains(&"sub/.claude/skills/review/SKILL.md"));
}

/// A `commands_changed` frame over the journal limit cannot be read: the
/// process is stopped at once, with the notice of `fix_on_host`.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_list_of_commands_over_the_journal_limit_stops_the_process() {
    let w = World::new().await;
    w.flag("too-long", true);
    w.hold(true);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 1).await;
    assert_eq!(notice.subject, "");
    assert!(notice.text.starts_with("Claude Code sent a list of commands"), "{}", notice.text);
    w.killed(&chat.chat_id, 1, 1).await;
}

/// The main folder of the project (5.10, card E66b): a worktree with no
/// `.claude/skills` of its own and a main folder whose `.claude/skills` has
/// a skill with `hooks` refuses the start; `read_project_config` and the
/// digest hold `<main>/.claude/…`; with the worktree's own
/// `.claude/skills` the main folder's is not read, and the start goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_the_main_folder_of_the_worktree() {
    let w = World::new().await;
    let main = w.main();
    write(&main.join(".claude/skills/deploy/SKILL.md"), HOOKED_SKILL);
    write(&main.join(".claude/settings.json"), r#"{"hooks":{}}"#);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "", "not a path of the workspace");
    assert_eq!(notice.text, format!("{REFUSED}<main>/.claude/skills/deploy/SKILL.md."));
    assert!(w.claude_starts().is_empty());
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            "<main>/.claude/skills/",
            "<main>/.claude/skills/deploy/",
            "<main>/.claude/skills/deploy/SKILL.md"
        ],
        "the settings of the main folder are not read"
    );
    assert_eq!(shown.digest.len(), 64);

    // Allowed with these bytes: the start goes on.
    w.allow(&shown.digest).await;
    w.c.retry(&chat.chat_id).await;
    w.ended(&chat.chat_id, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
    // One more byte in the main folder: the next prompt is not delivered.
    write(&main.join(".claude/skills/deploy/SKILL.md"), &format!("{HOOKED_SKILL} "));
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert!(notice.text.ends_with("<main>/.claude/skills/deploy/SKILL.md."), "{}", notice.text);
    w.wait_exits(&chat.chat_id, 1).await;

    // The worktree's own `.claude/skills`: the main folder's is not read.
    let folder = w.folder();
    write(&folder.join(".claude/skills/hello/SKILL.md"), PLAIN_SKILL);
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            ".claude/",
            ".claude/skills/",
            ".claude/skills/hello/",
            ".claude/skills/hello/SKILL.md"
        ]
    );
    w.c.retry(&chat.chat_id).await;
    w.ended(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 2);
    // `commands` and `agents` of the main folder are read while the
    // worktree has none of its own.
    write(
        &main.join(".claude/agents/helper.md"),
        "---\nname: helper\nmcpServers: {}\n---\nHelp.\n",
    );
    let shown = w.read().await;
    assert!(
        shown
            .files
            .iter()
            .any(|file| file.path == "<main>/.claude/agents/helper.md" && !file.plain),
        "{:?}",
        paths(&shown)
    );
    assert!(!paths(&shown).iter().any(|path| path.starts_with("<main>/.claude/skills")));
}

/// "None of its own" is decided as Claude Code decides it, following links:
/// a dangling `.claude/skills` link of the worktree is none, so the main
/// folder's skill with `hooks` is walked, and the start is refused.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_a_dangling_skills_link_of_the_worktree_is_none() {
    let w = World::new().await;
    write(&w.main().join(".claude/skills/deploy/SKILL.md"), HOOKED_SKILL);
    let folder = w.folder();
    std::fs::create_dir_all(folder.join(".claude")).expect("folder");
    std::os::unix::fs::symlink("/nonexistent-e66b-skills", folder.join(".claude/skills")).expect("link");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, "Reply with the single word: ready").await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert!(notice.text.contains("<main>/.claude/skills/deploy/SKILL.md"), "{}", notice.text);
    assert!(w.claude_starts().is_empty());
}

/// The main folder from the worktree's `.git` file as Claude Code reads it
/// (5.10, "The main folder, how it is found"): a `.git` file that points to
/// a fake folder of the workspace with no back-link is not read (the
/// store's main folder is walked, the fake is not shown); with a valid fake
/// structure (`worktrees/<name>` and a `gitdir` back-link), both are walked.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_the_main_folder_from_the_git_file_needs_its_back_link() {
    let w = World::new().await;
    let folder = w.folder();
    write(&w.main().join(".claude/skills/real/SKILL.md"), PLAIN_SKILL);
    let fake = folder.join("fake");
    write(&fake.join(".claude/skills/fake/SKILL.md"), HOOKED_SKILL);
    write(&fake.join(".git/worktrees/w/commondir"), "../..\n");
    write(
        &folder.join(".git"),
        &format!("gitdir: {}\n", fake.join(".git/worktrees/w").display()),
    );
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            "<main>/.claude/skills/",
            "<main>/.claude/skills/real/",
            "<main>/.claude/skills/real/SKILL.md"
        ]
    );
    write(
        &fake.join(".git/worktrees/w/gitdir"),
        &format!("{}\n", folder.join(".git").display()),
    );
    let shown = w.read().await;
    for path in ["<main>/.claude/skills/real/SKILL.md", "<main>/.claude/skills/fake/SKILL.md"] {
        assert!(paths(&shown).contains(&path), "{path}: {:?}", paths(&shown));
    }
    assert!(!shown.files.iter().all(|file| file.plain));
}

/// The main folder is found from the worktree's `.git` file, with no git
/// run; a command file of its `.claude/commands` that fails the line rule
/// is not plain, and a link in the place of its `.claude` is one entry
/// that is not plain.
#[tokio::test(flavor = "multi_thread")]
async fn e66b_the_main_folder_comes_from_the_git_file() {
    let w = World::new().await;
    let dot_git = std::fs::read_to_string(w.folder().join(".git")).expect("the .git file");
    assert!(dot_git.starts_with("gitdir: "), "{dot_git}");
    let main = w.main();
    write(&main.join(".claude/commands/status.md"), "The status: !`git status`\n");
    let shown = w.read().await;
    assert_eq!(paths(&shown), ["<main>/.claude/commands/", "<main>/.claude/commands/status.md"]);
    assert!(!shown.files[1].plain);
    // A link in the place of `.claude` of the main folder is not plain.
    std::fs::rename(main.join(".claude"), main.join("claude-real")).expect("move");
    std::os::unix::fs::symlink(Path::new("claude-real"), main.join(".claude")).expect("link");
    let shown = w.read().await;
    assert_eq!(paths(&shown), ["<main>/.claude"]);
    assert!(!shown.files[0].plain);
}
