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

use common::claude_world::{ClaudeWorld as World, REFUSED, found_in, paths};
use common::{git, write};
use pitwall_core::limits::PROJECT_CONFIG_FILES_MAX;
use pitwall_protocol::pb;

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
    assert!(w.c.w.tmp_files().is_empty(), "the list of git is removed: {:?}", w.c.w.tmp_files());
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

/// A skill that appears during a turn (written by the process itself in a
/// new folder `sub/deep/`, never listed: `user-invocable: false`) and a
/// `commands_changed` after it: the process is stopped at once, in its
/// turn. The owner allowed
/// `.claude/settings.json` with hooks before: the subject of the notice is
/// the entry below that failed, not the one that he allowed.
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

    w.plant(&[("sub/deep/.claude/skills/quiet/SKILL.md", QUIET_HOOKS)]);
    w.found(&[]);
    w.hold(true);
    w.c.retry(&chat.chat_id).await;
    let notice = w.refusal(&chat.chat_id, 2).await;
    assert_eq!(notice.subject, "sub/deep/.claude/skills/quiet/SKILL.md");
    assert_eq!(
        notice.text,
        format!("{REFUSED}.claude/settings.json, sub/deep/.claude/skills/quiet/SKILL.md.")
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
    assert!(w.c.w.tmp_files().is_empty(), "the list of git is removed: {:?}", w.c.w.tmp_files());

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
    assert!(w.c.w.tmp_files().is_empty(), "the lists are removed: {:?}", w.c.w.tmp_files());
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
    assert!(w.c.w.tmp_files().is_empty(), "the lists are removed: {:?}", w.c.w.tmp_files());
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
    write(&main.join("notes.txt"), "plain\n");
    for n in 0..50 {
        let package = main.join(format!("node_modules/p{n}"));
        std::fs::create_dir_all(&package).expect("folder");
        for f in 0..100 {
            std::fs::write(package.join(format!("f{f}.js")), "").expect("write");
        }
    }
    let project = w.c.w.open(&main).await;
    assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
    (main, w.c.w.only_workspace(&project.project_id))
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
