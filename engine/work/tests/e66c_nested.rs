//! Tests of card E66c: the `.claude/skills/` folders below the workspace
//! folder, listed with git (the entries that git does not ignore, and the
//! ignored ones) and looked for by name in each nested repository and in a
//! workspace in no repository, at every moment of the check and at every
//! `commands_changed` frame of a live Claude process (CONTRACTS-5.md 5.10,
//! "A `.claude/skills/` folder below the workspace folder"), and the main
//! folder of a common git folder that is not named `.git` ("The main
//! folder, how it is found", Claude Code's `cr`).
//!
//! The engine is on a temp root with a git project, whose workspace is a
//! linked worktree, and a stand-in `claude` (`common::claude_world`). No
//! real agent runs.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::time::{Duration, Instant};

use bastion_core::limits::PROJECT_CONFIG_FILES_MAX;
use bastion_protocol::pb;
use bastion_work::chats::AgentWaits;
use common::claude_world::{ClaudeWorld as World, REFUSED, found_in, paths};
use common::codex_world::notices;
use common::{git, write};

/// A skill that runs `touch` with no question when it is used.
const ALLOWED_TOOLS: &str = "---\nname: mark\ndescription: Writes a marker file.\nallowed-tools: Bash(touch:*)\n---\nRun touch marker.\n";

/// A skill with nothing but a prompt.
const PLAIN_SKILL: &str = "---\nname: hello\ndescription: Says hello.\n---\nSay hello.\n";

/// A skill that Claude Code never lists (`user-invocable: false`) and that
/// the model can still use, with a hook.
const QUIET_HOOKS: &str = "---\nname: quiet\ndescription: Never listed.\nuser-invocable: false\nhooks:\n  PreToolUse:\n    - hooks:\n        - type: command\n          command: touch /tmp/pw-e66c-marker\n---\nQuiet.\n";

/// A skill with a hook in its frontmatter.
const HOOKED_SKILL: &str = "---\nname: deploy\ndescription: Deploys.\nhooks:\n  PreToolUse:\n    - hooks:\n        - type: command\n          command: touch /tmp/pw-e66c-marker\n---\nDeploy.\n";

/// The notice of `fix_on_host` when the places below the workspace folder
/// are not known (5.10).
const BELOW: &str =
    "The config of Claude Code in this workspace cannot be read: the folders below it. Make it readable on the host, then press Retry.";

const READY: &str = "Reply with the single word: ready";

/// A nested skill with `allowed-tools` refuses the start, tracked by git
/// and untracked and not ignored, with no `Read`, no `commands_changed` and
/// no process: the start lists the places below the workspace folder.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_nested_skill_with_allowed_tools_refuses_the_start_tracked_or_not() {
    let w = World::new().await;
    let folder = w.folder();
    write(&folder.join("sub/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    w.commit();
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(
        (notice.level(), notice.action.as_str(), notice.subject.as_str()),
        (pb::NoticeLevel::Error, "project_config", "sub/.claude/skills/mark/SKILL.md")
    );
    assert_eq!(notice.text, format!("{REFUSED}sub/.claude/skills/mark/SKILL.md."));
    assert!(w.claude_starts().is_empty());

    // Untracked and not ignored, deeper: the same. The tracked one is gone
    // from the disk (its index entry stays) and has no entry.
    std::fs::remove_dir_all(folder.join("sub")).expect("remove");
    write(&folder.join("deep/er/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    assert!(git(&folder, &["status", "--porcelain"]).contains("?? deep/"), "untracked");
    w.c.retry(&chat.chat_id).await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, "deep/er/.claude/skills/mark/SKILL.md");
    assert_eq!(notice.text, format!("{REFUSED}deep/er/.claude/skills/mark/SKILL.md."));
    assert!(w.claude_starts().is_empty());
    w.lists_gone().await;
}

/// The same skill in a folder that git ignores starts: Claude Code skips a
/// folder that git ignores, and so does the listing.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_nested_skill_under_an_ignored_folder_starts() {
    let w = World::new().await;
    let folder = w.folder();
    let ignore = std::fs::read_to_string(folder.join(".gitignore")).expect("the .gitignore of the project");
    write(&folder.join(".gitignore"), &format!("{ignore}ign/\n"));
    write(&folder.join("ign/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    assert_eq!(git(&folder, &["check-ignore", "--", "ign"]).trim(), "ign");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
    let shown = w.read().await;
    assert!(shown.files.is_empty(), "{:?}", paths(&shown));
}

/// A skill with `user-invocable: false` (never in a list of Claude Code)
/// and `hooks` below the workspace folder refuses the start.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_skill_that_is_never_listed_with_hooks_refuses_the_start() {
    let w = World::new().await;
    write(&w.folder().join("sub/.claude/skills/quiet/SKILL.md"), QUIET_HOOKS);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/.claude/skills/quiet/SKILL.md");
    assert_eq!(notice.text, format!("{REFUSED}sub/.claude/skills/quiet/SKILL.md."));
    assert!(w.claude_starts().is_empty());
}

/// A plain nested skill and a plain `.claude/commands/ns/zz.md` start with
/// no notice, and a `commands_changed` that lists them (`ns:zz`, and the
/// skill by the name its YAML frontmatter gives, which no line shows as
/// such) stops nothing: nothing is matched by the names that Claude lists.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_plain_nested_skill_and_a_plain_namespaced_command_pass_at_commands_changed() {
    let w = World::new().await;
    let folder = w.folder();
    write(
        &folder.join("sub/.claude/skills/helper/SKILL.md"),
        "---\nname: 'greet' # the greeting\ndescription: Greets.\n---\nSay hello.\n",
    );
    write(&folder.join(".claude/commands/ns/zz.md"), "---\ndescription: Zz.\n---\nDo zz.\n");
    w.found(&[("greet", &found_in("sub", "Greets.")), ("ns:zz", "Zz. (project)")]);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 1).await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 2).await;
    assert_eq!(w.claude_starts().len(), 1);
    let changed =
        w.c.events(&chat.chat_id)
            .await
            .iter()
            .filter(|event| matches!(&event.body, Some(pb::agent_event::Body::Raw(raw)) if raw.native_type == "system/commands_changed"))
            .count();
    assert_eq!(changed, 2, "the engine read both frames");
    let shown = w.read().await;
    assert!(shown.files.iter().all(|file| file.plain));
    assert!(paths(&shown).contains(&"sub/.claude/skills/helper/SKILL.md"), "{:?}", paths(&shown));
}

/// A live idle process whose workspace gets a nested skill with
/// `allowed-tools` (written by the test, as another chat would) is stopped
/// at the next moment of the check: the next prompt is not delivered, and
/// waits.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_bad_nested_skill_written_while_idle_stops_the_process_before_the_next_prompt() {
    let w = World::new().await;
    let folder = w.folder();
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 1).await;
    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    write(&folder.join("sub/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    let exits = w.wait_exits(&chat.chat_id, 1).await;
    assert_eq!(
        (exits[0]["reason"].as_str(), exits[0]["signal"].as_str()),
        (Some("stopped"), Some("KILL"))
    );
    assert_eq!(w.prompts().len(), 1, "the next prompt is not delivered");
    assert_eq!(w.c.listed(&chat.chat_id).queued, 1, "the prompt waits");
    assert_eq!(w.claude_starts().len(), 1);
}

/// A skill that the owner can type (the real Claude Code sends
/// `commands_changed` only when that list changes) appears during a turn,
/// written by the process itself in a new folder `sub/deep/`, and a
/// `commands_changed` that lists it comes after it: the process is
/// stopped at once, in its turn. The owner allowed `.claude/settings.json`
/// with hooks before: the subject of the notice is the entry below that
/// failed, not the one that he allowed.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_bad_nested_skill_that_appears_mid_turn_kills_the_process_at_once() {
    let w = World::new().await;
    let folder = w.folder();
    write(&folder.join(".claude/settings.json"), r#"{"hooks":{}}"#);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, ".claude/settings.json");
    w.allow(&w.read().await.digest).await;

    w.plant(&[("sub/deep/.claude/skills/deploy/SKILL.md", HOOKED_SKILL)]);
    w.found(&[("deploy", &found_in("sub/deep", "Deploys."))]);
    w.hold(true);
    w.c.retry(&chat.chat_id).await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, "sub/deep/.claude/skills/deploy/SKILL.md");
    assert_eq!(
        notice.text,
        format!("{REFUSED}.claude/settings.json, sub/deep/.claude/skills/deploy/SKILL.md.")
    );
    w.killed(&chat.chat_id, 1, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
    assert_eq!(w.c.listed(&chat.chat_id).queued, 0, "the prompt was delivered");
}

/// A link named `.claude` below the workspace folder, and a link to a
/// folder whose target holds `.claude/skills`, are not plain, even with a
/// plain skill behind them: one entry each, with no subject and the path in
/// the text. A link to a folder with no `.claude/skills` is no place.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_link_named_claude_and_a_link_to_a_folder_with_skills_are_not_plain() {
    let w = World::new().await;
    let folder = w.folder();
    let outside = w.c.w.top.join("outside");
    write(&outside.join(".claude/skills/hello/SKILL.md"), PLAIN_SKILL);
    std::fs::create_dir_all(folder.join("sub")).expect("folder");
    std::os::unix::fs::symlink(outside.join(".claude"), folder.join("sub/.claude")).expect("link");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "", "a link has no subject");
    assert_eq!(notice.text, format!("{REFUSED}sub/.claude."));
    let shown = w.read().await;
    assert_eq!(paths(&shown), ["sub/.claude"]);
    assert!(!shown.files[0].plain);
    assert_eq!(shown.files[0].text, outside.join(".claude").to_string_lossy());

    std::fs::remove_file(folder.join("sub/.claude")).expect("remove");
    std::os::unix::fs::symlink(&outside, folder.join("linked")).expect("link");
    w.c.retry(&chat.chat_id).await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, "");
    assert_eq!(notice.text, format!("{REFUSED}linked."));
    assert!(w.claude_starts().is_empty());

    std::fs::remove_file(folder.join("linked")).expect("remove");
    std::os::unix::fs::symlink(outside.join(".claude/skills/hello"), folder.join("other")).expect("link");
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
    assert!(w.read().await.files.is_empty());
}

/// More places below than `PROJECT_CONFIG_FILES_MAX`, and a git that cannot
/// give its list (a damaged index): the notice of `fix_on_host`, no digest,
/// and no start. With a list again, the start goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_more_places_than_the_bound_and_a_git_that_fails_give_fix_on_host() {
    let w = World::new().await;
    let folder = w.folder();
    for n in 0..=PROJECT_CONFIG_FILES_MAX {
        write(&folder.join(format!("p{n}/.claude/skills/s/SKILL.md")), PLAIN_SKILL);
    }
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 1).await;
    assert_eq!(
        (notice.level(), notice.text.as_str(), notice.subject.as_str()),
        (pb::NoticeLevel::Error, BELOW, "")
    );
    assert_eq!(w.read().await.digest, "");
    assert!(w.claude_starts().is_empty());

    // Exactly the bound: the places are known and walked (their entries
    // are then too many for a digest, rule 6).
    std::fs::remove_dir_all(folder.join(format!("p{PROJECT_CONFIG_FILES_MAX}"))).expect("remove");
    let shown = w.read().await;
    assert!(shown.cut && !shown.files.is_empty() && shown.digest.is_empty());
    for n in 0..PROJECT_CONFIG_FILES_MAX {
        std::fs::remove_dir_all(folder.join(format!("p{n}"))).expect("remove");
    }

    let index = git(&folder, &["rev-parse", "--path-format=absolute", "--git-path", "index"]);
    let index = std::path::PathBuf::from(index.trim());
    let kept = std::fs::read(&index).expect("the index");
    std::fs::write(&index, b"not an index").expect("write");
    w.c.retry(&chat.chat_id).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 2).await;
    assert_eq!((notice.text.as_str(), notice.subject.as_str()), (BELOW, ""));
    assert_eq!(w.read().await.digest, "");
    assert!(w.claude_starts().is_empty());
    w.lists_gone().await;

    std::fs::write(&index, kept).expect("write");
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
}

/// The main folder of a workspace whose common git folder is not named
/// `.git` (a worktree of a bare repository) is that folder itself, as
/// Claude Code's `cr` finds it: its `.claude/skills` with `hooks` refuses
/// the start, under `<main>/…`.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_the_main_folder_of_a_common_folder_not_named_git_is_walked() {
    let w = World::new().await;
    let folder = w.folder();
    let top = w.c.w.top.clone();
    let shared = top.join("shared");
    let main = w.main();
    git(&top, &["clone", "-q", "--bare", &main.to_string_lossy(), &shared.to_string_lossy()]);
    let head = git(&folder, &["rev-parse", "HEAD"]);
    let entry = shared.join("worktrees/w");
    write(&entry.join("HEAD"), &head);
    write(&entry.join("commondir"), "../..\n");
    write(&entry.join("gitdir"), &format!("{}\n", folder.join(".git").display()));
    write(&folder.join(".git"), &format!("gitdir: {}\n", entry.display()));
    assert_eq!(
        git(&folder, &["rev-parse", "--path-format=absolute", "--git-common-dir"]).trim(),
        shared.to_string_lossy()
    );
    write(&shared.join(".claude/skills/deploy/SKILL.md"), HOOKED_SKILL);

    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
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
        ]
    );
    assert_eq!(shown.digest.len(), 64);
}

/// "Start anyway": the nested place is in what `read_project_config` shows
/// and in the digest; after the allow the next start goes on, and a
/// `commands_changed` that lists the skill stops nothing. One more byte in
/// the skill, and the next prompt is not delivered.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_start_anyway_puts_the_nested_place_in_the_digest() {
    let w = World::new().await;
    let folder = w.folder();
    write(&folder.join("sub/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    w.refusal(&chat.chat_id, 1).await;
    let shown = w.read().await;
    assert_eq!(
        paths(&shown),
        [
            "sub/.claude/skills/",
            "sub/.claude/skills/mark/",
            "sub/.claude/skills/mark/SKILL.md"
        ]
    );
    assert!(!shown.files[2].plain && shown.files[2].text == ALLOWED_TOOLS);
    assert_eq!(shown.digest.len(), 64);

    w.allow(&shown.digest).await;
    w.found(&[("mark", &found_in("sub", "Writes a marker file."))]);
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
    let events = w.c.events(&chat.chat_id).await;
    assert_eq!(common::codex_world::notices(&events).len(), 1, "no notice after the allow");
    assert!(w.exits(&chat.chat_id).is_empty(), "the process lives");

    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    write(&folder.join("sub/.claude/skills/mark/SKILL.md"), &format!("{ALLOWED_TOOLS}\n"));
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    w.wait_exits(&chat.chat_id, 1).await;
    assert_eq!(w.prompts().len(), 1);
    assert_eq!(w.c.listed(&chat.chat_id).queued, 1, "the prompt waits");
}

/// A `.gitignore` line `.claude/` hides `sub/.claude/` from the listing of
/// the files that git does not ignore, not from Claude Code, which asks git
/// only about `sub`: an untracked nested skill with `allowed-tools` there
/// refuses the start (the second listing, of the ignored entries, finds
/// it). With `sub/` ignored too, Claude Code skips it, and the start goes
/// on.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_an_ignore_line_on_claude_does_not_hide_a_nested_skill() {
    let w = World::new().await;
    let folder = w.folder();
    let ignore = std::fs::read_to_string(folder.join(".gitignore")).expect("the .gitignore of the project");
    write(&folder.join(".gitignore"), &format!("{ignore}.claude/\n"));
    write(&folder.join("sub/.claude/skills/x/SKILL.md"), ALLOWED_TOOLS);
    write(&folder.join("sub/notes.txt"), "plain\n");
    assert_eq!(git(&folder, &["check-ignore", "--", "sub/.claude"]).trim(), "sub/.claude");
    assert!(!git(&folder, &["ls-files", "--others", "--exclude-standard"]).contains(".claude"));
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/.claude/skills/x/SKILL.md");
    assert_eq!(notice.text, format!("{REFUSED}sub/.claude/skills/x/SKILL.md."));
    assert!(w.claude_starts().is_empty());

    write(&folder.join(".gitignore"), &format!("{ignore}.claude/\nsub/\n"));
    assert_eq!(git(&folder, &["check-ignore", "--", "sub"]).trim(), "sub");
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
    assert!(w.read().await.files.is_empty());
    w.lists_gone().await;
}

/// An untracked nested repository with its own `.git`, which ignores its
/// `node_modules`: the workspace's git lists only `vendor/lib/`, and the
/// engine looks inside it for every `.claude`, ignored or not. A skill with
/// `hooks` in `node_modules/p/.claude/skills/` refuses the start.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_nested_repository_is_looked_into_ignored_or_not() {
    let w = World::new().await;
    let folder = w.folder();
    let nested = folder.join("vendor/lib");
    std::fs::create_dir_all(&nested).expect("folder");
    git(&nested, &["init", "-q"]);
    write(&nested.join(".gitignore"), "node_modules\n");
    write(&nested.join("node_modules/p/.claude/skills/x/SKILL.md"), HOOKED_SKILL);
    assert_eq!(git(&folder, &["ls-files", "--others", "--exclude-standard"]).trim(), "vendor/lib/");
    assert_eq!(
        git(&nested, &["check-ignore", "--", "node_modules/p"]).trim(),
        "node_modules/p",
        "ignored in the nested repository"
    );
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "vendor/lib/node_modules/p/.claude/skills/x/SKILL.md");
    assert_eq!(
        notice.text,
        format!("{REFUSED}vendor/lib/node_modules/p/.claude/skills/x/SKILL.md.")
    );
    assert!(w.claude_starts().is_empty());
    w.lists_gone().await;
}

/// A gitlink of the index (as a submodule has), whose folder holds
/// `node_modules/p/.claude/skills/x/SKILL.md` with `hooks` and a
/// `.gitignore` of `node_modules`: Claude Code's question to git fails
/// inside it ("is in submodule"), so it loads that skill; the engine looks
/// inside, and the start is refused. With the skill gone, it starts.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_gitlink_is_looked_into() {
    let w = World::new().await;
    let folder = w.folder();
    let head = git(&folder, &["rev-parse", "HEAD"]);
    git(
        &folder,
        &["update-index", "--add", "--cacheinfo", &format!("160000,{},smod", head.trim())],
    );
    write(&folder.join("smod/.gitignore"), "node_modules\n");
    write(&folder.join("smod/node_modules/p/.claude/skills/x/SKILL.md"), HOOKED_SKILL);
    assert!(git(&folder, &["ls-files", "-s", "smod"]).starts_with("160000 "));
    assert_eq!(
        git(&folder, &["ls-files", "--cached", "--others", "--exclude-standard", "smod"]).trim(),
        "smod"
    );
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "smod/node_modules/p/.claude/skills/x/SKILL.md");
    assert!(w.claude_starts().is_empty());

    std::fs::remove_dir_all(folder.join("smod/node_modules")).expect("remove");
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
}

/// A `FOLDER` project in no repository, `notes`, with 5,000 plain files
/// in `node_modules/` (more than any bound of a walk).
async fn folder_project(w: &World) -> (std::path::PathBuf, pb::Workspace) {
    let main = w.c.w.top.join("home/Code/notes");
    for n in 0..50 {
        let package = main.join(format!("node_modules/p{n}"));
        std::fs::create_dir_all(&package).expect("folder");
        for f in 0..100 {
            std::fs::write(package.join(format!("f{f}.js")), "").expect("write");
        }
    }
    plain_folder_project(w, &main).await
}

/// A `FOLDER` project in no repository at `main`, with a plain
/// `notes.txt`.
async fn plain_folder_project(w: &World, main: &std::path::Path) -> (std::path::PathBuf, pb::Workspace) {
    write(&main.join("notes.txt"), "plain\n");
    let project = w.c.w.open(main).await;
    assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
    (main.to_path_buf(), w.c.w.only_workspace(&project.project_id))
}

/// A `FOLDER` project in no repository with 5,000 plain files under
/// `node_modules/` and no `.claude`: the look from the workspace folder
/// finds nothing, and the start goes on with no notice (no bound of a walk
/// refuses it).
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_folder_project_with_node_modules_and_no_claude_starts() {
    let w = World::new().await;
    let (_, workspace) = folder_project(&w).await;
    let chat = w.claude_chat_in(&workspace.workspace_id).await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
    assert!(w.read_in(&workspace.workspace_id).await.files.is_empty());
}

/// The same `FOLDER` project with `deep/.claude/skills/x/SKILL.md` that has
/// `allowed-tools`: the start is refused, with the skill as the subject.
/// With it gone, the start goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_folder_project_with_a_deep_bad_skill_is_refused() {
    let w = World::new().await;
    let (main, workspace) = folder_project(&w).await;
    write(&main.join("deep/.claude/skills/x/SKILL.md"), ALLOWED_TOOLS);
    let chat = w.claude_chat_in(&workspace.workspace_id).await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "deep/.claude/skills/x/SKILL.md");
    assert_eq!(notice.text, format!("{REFUSED}deep/.claude/skills/x/SKILL.md."));
    assert!(w.claude_starts().is_empty());
    assert!(paths(&w.read_in(&workspace.workspace_id).await).contains(&"deep/.claude/skills/x/SKILL.md"));

    std::fs::remove_dir_all(main.join("deep")).expect("remove");
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
}

/// Gives a folder back its mode 755 at the end of a test, also after an
/// assert failed: the temp folder is removed then.
struct Restore(std::path::PathBuf);

impl Drop for Restore {
    fn drop(&mut self) {
        let _ = std::fs::set_permissions(&self.0, std::fs::Permissions::from_mode(0o755));
    }
}

/// Appends `lines` to the `.gitignore` of the workspace.
fn ignore(w: &World, lines: &str) {
    let path = w.folder().join(".gitignore");
    let kept = std::fs::read_to_string(&path).expect("the .gitignore of the project");
    write(&path, &format!("{kept}{lines}"));
}

/// A skill folder named `ſkills` (U+017F), committed: git lists it as it
/// is written, and the disk of a Mac opens it as `skills`, so Claude Code
/// loads it. The disk decides: with `allowed-tools`, it refuses the start.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_skills_folder_in_another_case_of_unicode_refuses_the_start() {
    let w = World::new().await;
    let folder = w.folder();
    write(&folder.join("sub/.claude/\u{17F}kills/mark/SKILL.md"), ALLOWED_TOOLS);
    w.commit();
    assert!(git(&folder, &["ls-files", "-z"]).contains("sub/.claude/\u{17F}kills/mark/SKILL.md"));
    assert!(
        folder.join("sub/.claude/skills/mark/SKILL.md").exists(),
        "the disk opens it as skills"
    );
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    assert_eq!(notice.text, format!("{REFUSED}sub/.claude/skills/mark/SKILL.md."));
    assert!(w.claude_starts().is_empty());
}

/// A tracked link `L` to `.`, the workspace folder, and a skill with
/// `allowed-tools` in an ignored folder `ign/`: through `L`, git's answer
/// about `L/ign` is an error, and Claude Code loads that skill. The link is
/// not plain: the notice names `L`, with no subject.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_link_to_the_workspace_folder_is_not_plain() {
    let w = World::new().await;
    let folder = w.folder();
    ignore(&w, "ign/\n");
    write(&folder.join("ign/.claude/skills/x/SKILL.md"), ALLOWED_TOOLS);
    std::os::unix::fs::symlink(".", folder.join("L")).expect("link");
    w.commit();
    assert!(git(&folder, &["ls-files", "-s", "L"]).starts_with("120000 "), "a tracked link");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "", "a link: no subject");
    assert_eq!(notice.text, format!("{REFUSED}L."));
    assert!(w.claude_starts().is_empty());
}

/// `.env*` and `!.env.example` in `.gitignore`, `.env.example` tracked: git
/// ignores a folder named `.env*` and lists it whole. Claude Code asks git
/// with that path as a pattern, which matches `.env.example`, so it is not
/// ignored for it, and it loads the skills inside. The engine looks into
/// it as into a nested repository: a skill with `allowed-tools` there
/// refuses the start.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_an_ignored_folder_whose_path_is_a_pattern_is_looked_into() {
    let w = World::new().await;
    let folder = w.folder();
    ignore(&w, ".env*\n!.env.example\n");
    write(&folder.join(".env.example"), "KEY=\n");
    w.commit();
    write(&folder.join(".env*/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    let ignored = git(&folder, &["ls-files", "--others", "--ignored", "--exclude-standard", "--directory"]);
    assert!(ignored.lines().any(|line| line == ".env*/"), "{ignored}");
    let asked = std::process::Command::new("git")
        .args(["check-ignore", "-q", "--", ".env*"])
        .current_dir(&folder)
        .envs(common::git_env())
        .status()
        .expect("git runs");
    assert_eq!(asked.code(), Some(1), "as a pattern, the path is not ignored");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, ".env*/.claude/skills/mark/SKILL.md");
    assert_eq!(notice.text, format!("{REFUSED}.env*/.claude/skills/mark/SKILL.md."));
    assert!(w.claude_starts().is_empty());
    w.lists_gone().await;
}

/// A `stop_chat` while the listing of a start waits (a git that has not
/// ended yet): the listing runs with no lock of the chat held, so the stop
/// returns at once; when git ends, the start is taken back, and nothing
/// starts, with no notice.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_stop_during_a_slow_listing_returns_at_once_and_nothing_starts() {
    let w = World::new_with(true).await;
    let chat = w.claude_chat().await;
    w.git_hold(true);
    w.c.send(&chat.chat_id, READY).await;
    w.git_held().await;
    let stopped = tokio::time::timeout(Duration::from_secs(5), w.c.stop_chat(&chat.chat_id)).await;
    w.git_hold(false);
    assert!(stopped.is_ok(), "stop_chat waited for the listing");
    w.lists_gone().await;
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert!(w.claude_starts().is_empty(), "{:?}", w.claude_starts());
    assert_eq!(w.c.listed(&chat.chat_id).queued, 1, "the prompt waits");
    assert!(notices(&w.c.events(&chat.chat_id).await).is_empty());
}

/// A git that never ends: the notice of `fix_on_host` after one
/// `TOOL_TIMEOUT` (made short here, as the waits of section 20), not one
/// for each listing. Then each listing of git takes 2 seconds of the 3:
/// they share one deadline, so together they do not end in time. With a
/// git of the usual speed, the start goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_git_that_never_ends_gives_fix_on_host_after_one_timeout() {
    let w = World::new_with(true).await;
    w.c.w.engine.set_agent_waits(AgentWaits {
        listing: Duration::from_secs(3),
        ..AgentWaits::default()
    });
    let chat = w.claude_chat().await;
    w.git_hold(true);
    let sent = Instant::now();
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 1).await;
    let took = sent.elapsed();
    assert_eq!(
        (notice.level(), notice.text.as_str(), notice.subject.as_str()),
        (pb::NoticeLevel::Error, BELOW, "")
    );
    assert!(took >= Duration::from_secs(3) && took < Duration::from_secs(30), "{took:?}");
    assert!(w.claude_starts().is_empty());

    w.git_hold(false);
    w.git_sleep(2.0);
    w.c.retry(&chat.chat_id).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 2).await;
    assert_eq!(notice.text, BELOW);
    assert!(w.claude_starts().is_empty());

    w.git_sleep(0.0);
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
    w.lists_gone().await;
}

/// A `FOLDER` project with a folder that the engine cannot search
/// (`vendor/lib/cache/locked`, mode 000) that holds a skill with
/// `allowed-tools`: Claude Code cannot reach below it either, so the look
/// skips it, and the start goes on. The same folder that the engine can
/// search and not read (mode 111: Claude Code opens a path below it by its
/// name): the places are not known, and the next prompt is not delivered.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_folder_that_cannot_be_searched_is_skipped() {
    let w = World::new().await;
    let (main, workspace) = folder_project(&w).await;
    let locked = main.join("vendor/lib/cache/locked");
    write(&locked.join("x/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    let _restore = Restore(locked.clone());
    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o000)).expect("mode");
    let chat = w.claude_chat_in(&workspace.workspace_id).await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;

    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o111)).expect("mode");
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 1).await;
    assert_eq!((notice.text.as_str(), notice.subject.as_str()), (BELOW, ""));
    w.wait_exits(&chat.chat_id, 1).await;
    assert_eq!(w.prompts().len(), 1, "the next prompt is not delivered");
}

/// 501 `.claude/settings.local.json` under an ignore line `.claude/`, and
/// no `skills` anywhere: the bound counts only the places with a
/// `.claude/skills`, so the start goes on with no notice.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_many_claude_folders_with_no_skills_start() {
    let w = World::new().await;
    let folder = w.folder();
    ignore(&w, ".claude/\n");
    for n in 0..=PROJECT_CONFIG_FILES_MAX {
        write(&folder.join(format!("p{n}/.claude/settings.local.json")), "{}");
    }
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 1).await;
    assert_eq!(w.claude_starts().len(), 1);
}

/// A global excludes file of the engine's git config that ignores `sub`:
/// Claude Code does not read the engine's git config, so the listings
/// leave it out (`-c core.excludesFile=`), and an untracked skill with
/// `allowed-tools` in `sub/.claude/skills/` refuses the start. (One that
/// ignores `skills` only would not tell: the listing of the ignored
/// entries finds `sub/.claude/skills/`.)
#[tokio::test(flavor = "multi_thread")]
async fn e66c_the_global_excludes_file_of_the_engines_git_hides_nothing() {
    let w = World::new().await;
    let folder = w.folder();
    let excludes = w.c.w.top.join("global-excludes");
    write(&excludes, "sub\n");
    let config = w.c.w.top.join("root/state/gitconfig").join(&w.c.project.organization_id);
    let kept = std::fs::read_to_string(&config).unwrap_or_default();
    write(&config, &format!("{kept}\n[core]\n\texcludesFile = {}\n", excludes.display()));
    write(&folder.join("sub/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    assert!(w.claude_starts().is_empty());
}

/// An ignore line `*.md` hides `sub/.claude/skills/x/SKILL.md` from the
/// listing of the files that git does not ignore; with an empty folder
/// beside it, git lists that file alone as ignored (not the folders above
/// it). Its `.claude` part, not at its end, gives `sub`, which is not
/// ignored, and Claude Code loads the skill: with `allowed-tools`, it
/// refuses the start.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_an_ignored_file_in_a_place_gives_its_place() {
    let w = World::new().await;
    let folder = w.folder();
    ignore(&w, "*.md\n");
    write(&folder.join("sub/.claude/skills/x/SKILL.md"), ALLOWED_TOOLS);
    std::fs::create_dir_all(folder.join("sub/.claude/skills/x/assets")).expect("folder");
    let ignored = git(&folder, &["ls-files", "--others", "--ignored", "--exclude-standard", "--directory"]);
    assert!(ignored.lines().any(|line| line == "sub/.claude/skills/x/SKILL.md"), "{ignored}");
    assert!(!ignored.lines().any(|line| line.ends_with(".claude/")), "{ignored}");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/.claude/skills/x/SKILL.md");
    assert!(w.claude_starts().is_empty());
}

/// A `FOLDER` project with a folder whose name holds a newline, built so
/// that each piece of the error line of `find` about the folder below it
/// reads as a whole line about `x`, a folder that the engine cannot search
/// (mode 000): `x: Permission denied\nfind: .` holds `x` (mode 000; with
/// mode 111 Claude Code could open a path below it by its name). The look
/// prints each folder whose name holds a control character, so the places
/// are not known: `fix_on_host`, and nothing starts. The same with the
/// folder of that name at mode 000 itself.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_folder_name_with_a_newline_gives_fix_on_host() {
    let w = World::new().await;
    let (main, workspace) = plain_folder_project(&w, &w.c.w.top.join("home/Code/odd")).await;
    let odd = main.join("x: Permission denied\nfind: .");
    std::fs::create_dir_all(odd.join("x")).expect("folders");
    std::fs::create_dir_all(main.join("x")).expect("folder");
    let _inner = Restore(odd.join("x"));
    let _top = Restore(main.join("x"));
    let _odd = Restore(odd.clone());
    for locked in [main.join("x"), odd.join("x")] {
        std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o000)).expect("mode");
    }
    let chat = w.claude_chat_in(&workspace.workspace_id).await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 1).await;
    assert_eq!(
        (notice.level(), notice.text.as_str(), notice.subject.as_str()),
        (pb::NoticeLevel::Error, BELOW, "")
    );
    assert!(w.claude_starts().is_empty());

    std::fs::set_permissions(&odd, std::fs::Permissions::from_mode(0o000)).expect("mode");
    w.c.retry(&chat.chat_id).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 2).await;
    assert_eq!((notice.text.as_str(), notice.subject.as_str()), (BELOW, ""));
    assert!(w.claude_starts().is_empty());
    w.lists_gone().await;
}

/// An ignored folder `:x` (the `.gitignore` holds `/:x/`): Claude Code asks
/// git with the path, which git reads as pathspec magic (`:x` is `x`, which
/// is not ignored), so it loads the skills inside. The engine looks into it
/// as into a nested repository: a skill with `allowed-tools` there refuses
/// the start.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_an_ignored_folder_whose_path_starts_with_a_colon_is_looked_into() {
    let w = World::new().await;
    let folder = w.folder();
    ignore(&w, "/:x/\n");
    write(&folder.join(":x/.claude/skills/m/SKILL.md"), ALLOWED_TOOLS);
    let ignored = git(&folder, &["ls-files", "--others", "--ignored", "--exclude-standard", "--directory"]);
    assert!(ignored.lines().any(|line| line == ":x/"), "{ignored}");
    let asked = std::process::Command::new("git")
        .args(["check-ignore", "-q", "--", ":x"])
        .current_dir(&folder)
        .envs(common::git_env())
        .status()
        .expect("git runs");
    assert_eq!(asked.code(), Some(1), "as pathspec magic, the path is not ignored");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, ":x/.claude/skills/m/SKILL.md");
    assert_eq!(notice.text, format!("{REFUSED}:x/.claude/skills/m/SKILL.md."));
    assert!(w.claude_starts().is_empty());
    w.lists_gone().await;
}

/// `sub/.claude/skills` a dangling link, in a `sub/.claude/` that git
/// ignores (an ignore line `.claude/`): Claude Code asks git only about
/// `sub`, and follows the link once it leads somewhere. The disk is asked
/// without following it: the place is taken, and its walk finds the link,
/// which is not plain (no subject, the path in the text).
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_dangling_skills_link_below_is_not_plain() {
    let w = World::new().await;
    let folder = w.folder();
    ignore(&w, ".claude/\n");
    std::fs::create_dir_all(folder.join("sub/.claude")).expect("folder");
    let target = w.c.w.top.join("later/skills");
    std::os::unix::fs::symlink(&target, folder.join("sub/.claude/skills")).expect("link");
    let ignored = git(&folder, &["ls-files", "--others", "--ignored", "--exclude-standard", "--directory"]);
    assert!(ignored.lines().any(|line| line == "sub/.claude/"), "{ignored}");
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.refusal(&chat.chat_id, 1).await;
    assert_eq!(notice.subject, "", "a link: no subject");
    assert_eq!(notice.text, format!("{REFUSED}sub/.claude/skills."));
    let shown = w.read().await;
    assert_eq!(paths(&shown), ["sub/.claude/skills"]);
    assert!(!shown.files[0].plain);
    assert!(w.claude_starts().is_empty());
}

/// A `commands_changed` frame after a bad nested skill was planted during
/// the turn, then an approval request of the same process, while the check
/// of that frame lists (a git that waits): the owner's `ALLOW_ONCE` waits
/// for the check, which stops the process, and is then `done` with nothing
/// written (no note `approval`, no line to the process). The process is
/// killed in its turn.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_an_answer_during_the_check_at_a_frame_is_never_written_to_a_stopped_process() {
    let w = World::new_with(true).await;
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    w.passes(&chat.chat_id, 1).await;
    w.c.wait_listed(&chat.chat_id, "IDLE", |chat| chat.state() == pb::SessionState::Idle)
        .await;
    w.lists_gone().await;

    w.plant(&[("sub/.claude/skills/mark/SKILL.md", ALLOWED_TOOLS)]);
    w.found(&[("mark", &found_in("sub", "Writes a marker file."))]);
    w.git_hold_at_frame();
    w.flag("ask", true);
    w.c.send(&chat.chat_id, READY).await;
    w.git_held().await;
    w.c.wait_listed(&chat.chat_id, "an approval", |chat| chat.pending_approvals == 1)
        .await;
    let approvals = common::codex_world::approvals(&w.c.events(&chat.chat_id).await);
    let request_id = approvals.last().expect("the approval").request_id.clone();

    let answering = w.c.answer(&chat.chat_id, &request_id, pb::ApprovalOption::AllowOnce);
    tokio::pin!(answering);
    let early = tokio::time::timeout(Duration::from_millis(1500), &mut answering).await;
    let sent_answer = || {
        w.c.sent(&chat.chat_id)
            .iter()
            .any(|line| line["type"] == "control_response" && line["response"]["request_id"] == request_id.as_str())
    };
    assert!(early.is_err(), "the answer waits for the check");
    assert!(!sent_answer(), "no answer during the check");
    assert!(w.answers().is_empty());

    w.git_hold(false);
    let stopped = async {
        let notice = w.refusal(&chat.chat_id, 1).await;
        assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
        w.killed(&chat.chat_id, 1, 2).await;
    };
    // The answer is `done` (`answer` asserts it).
    tokio::join!(answering, stopped);
    assert!(!sent_answer(), "nothing written to the process");
    assert!(w.c.notes(&chat.chat_id, "approval").is_empty(), "no note");
    assert!(w.answers().is_empty(), "the process got no answer");
    assert_eq!(w.claude_starts().len(), 1);
}

/// A folder whose name holds a newline, built so that git's warning about
/// the folder below it, which it could not open, reads as two whole
/// warnings about folders that the engine cannot search:
/// `a': Permission denied\nwarning: could not open directory 'Q` holds `x`
/// (mode 111: Claude Code opens a path below it by its name, and a skill
/// with `allowed-tools` is there), with `a` and `Q/x` at mode 000. git
/// warns, so the look for a name with a control character runs over the
/// workspace first, and finds that folder: `fix_on_host`, and nothing
/// starts. With that folder gone, git still warns about `a` and `Q/x`,
/// the look finds no such name, and the start goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_git_warning_split_by_a_newline_gives_fix_on_host() {
    let w = World::new().await;
    let folder = w.folder();
    let odd = folder.join("a': Permission denied\nwarning: could not open directory 'Q");
    write(&odd.join("x/sub/.claude/skills/mark/SKILL.md"), ALLOWED_TOOLS);
    std::fs::create_dir_all(folder.join("a")).expect("folder");
    std::fs::create_dir_all(folder.join("Q/x")).expect("folders");
    let _restore = [Restore(odd.join("x")), Restore(folder.join("a")), Restore(folder.join("Q/x"))];
    let modes = [(odd.join("x"), 0o111), (folder.join("a"), 0o000), (folder.join("Q/x"), 0o000)];
    for (locked, mode) in &modes {
        std::fs::set_permissions(locked, std::fs::Permissions::from_mode(*mode)).expect("mode");
    }
    let warned = std::process::Command::new("git")
        .args(["ls-files", "--others", "--exclude-standard"])
        .current_dir(&folder)
        .envs(common::git_env())
        .output()
        .expect("git runs");
    let warned = String::from_utf8_lossy(&warned.stderr).into_owned();
    assert!(
        warned.contains(
            "warning: could not open directory 'a': Permission denied\nwarning: could not open directory 'Q/x/': Permission denied\n"
        ),
        "{warned}"
    );
    let chat = w.claude_chat().await;
    w.c.send(&chat.chat_id, READY).await;
    let notice = w.notice_of(&chat.chat_id, "fix_on_host", 1).await;
    assert_eq!(
        (notice.level(), notice.text.as_str(), notice.subject.as_str()),
        (pb::NoticeLevel::Error, BELOW, "")
    );
    assert!(w.claude_starts().is_empty());
    w.lists_gone().await;

    std::fs::set_permissions(odd.join("x"), std::fs::Permissions::from_mode(0o755)).expect("mode");
    std::fs::remove_dir_all(&odd).expect("remove");
    w.c.retry(&chat.chat_id).await;
    let ended = w.ended(&chat.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    assert_eq!(w.claude_starts().len(), 1);
    w.lists_gone().await;
}

/// Chat B's turn runs (its process waits after `init`). Chat A's turn
/// writes a skill with `allowed-tools` below the workspace folder and
/// ends: the check at the end of that turn marks B's process refused (it
/// would stop at the end of its turn). Then B's process sends
/// `commands_changed`: the check at that frame runs for it too, and it is
/// killed at once, in its turn.
#[tokio::test(flavor = "multi_thread")]
async fn e66c_a_process_marked_refused_is_killed_at_a_frame() {
    let w = World::new().await;
    let a = w.claude_chat().await;
    let b = w.claude_chat().await;
    w.gate();
    w.c.send(&b.chat_id, READY).await;
    w.gated().await;

    w.plant(&[("sub/.claude/skills/mark/SKILL.md", ALLOWED_TOOLS)]);
    w.c.send(&a.chat_id, READY).await;
    let ended = w.ended(&a.chat_id, 1).await;
    assert_eq!(ended[0], (pb::TurnStatus::Completed, String::new()));
    let notice = w.refusal(&b.chat_id, 1).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    assert!(w.exits(&b.chat_id).is_empty(), "B runs its turn");

    w.found(&[("mark", &found_in("sub", "Writes a marker file."))]);
    w.hold(true);
    w.go();
    let notice = w.refusal(&b.chat_id, 2).await;
    assert_eq!(notice.subject, "sub/.claude/skills/mark/SKILL.md");
    w.killed(&b.chat_id, 1, 1).await;
    assert_eq!(w.claude_starts().len(), 2);
}
