//! Test of card E37: the chats through the real `bastiond` and the tool
//! `bastion`, as two processes and with no app. `claude` is a wrapper
//! script around the replay agent of `tests/claude-stream/`: the real
//! `claude` never runs here. CONTRACTS-3.md sections 6, 8 and 11.

use std::path::Path;
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

use bastion_core::Paths;

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");
const TOOL: &str = env!("CARGO_BIN_EXE_bastion");
const REPLAY: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/claude-stream/replay_agent.py");

/// Kills what a test started, also when the test fails.
struct Reaper(Vec<Child>);

impl Drop for Reaper {
    fn drop(&mut self) {
        for child in &mut self.0 {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

/// An engine with the role `local`: no tailnet, no LaunchAgent. Its home
/// folder is under the folder of the test.
fn start(top: &Path) -> Child {
    Command::new(ENGINE)
        .args(["--role", "local", "--name", "E37 test", "--root"])
        .arg(top.join("root"))
        .env("SHELL", "/bin/sh")
        .env("HOME", top.join("home"))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .expect("bastiond starts")
}

fn tool(top: &Path, args: &[&str]) -> Output {
    Command::new(TOOL)
        .arg("--root")
        .arg(top.join("root"))
        .args(args)
        .env("HOME", top.join("home"))
        .output()
        .expect("the tool runs")
}

fn ok(top: &Path, args: &[&str]) -> String {
    let output = tool(top, args);
    assert!(
        output.status.success(),
        "bastion {args:?}: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).expect("utf-8")
}

fn wait_until(what: &str, mut ready: impl FnMut() -> bool) {
    let started = Instant::now();
    while !ready() {
        assert!(started.elapsed() < Duration::from_secs(60), "not in 60 seconds: {what}");
        std::thread::sleep(Duration::from_millis(30));
    }
}

fn first_word(text: &str) -> String {
    text.split_whitespace().next().unwrap_or_default().to_string()
}

/// The line of `chat read` with this kind, as its words.
fn line_of<'a>(read: &'a str, kind: &str) -> Option<Vec<&'a str>> {
    read.lines()
        .map(|line| line.split_whitespace().collect::<Vec<_>>())
        .find(|words| words.get(1) == Some(&kind))
}

#[test]
fn e37_a_chat_from_the_command_line_with_the_real_engine() {
    let dir = tempfile::Builder::new().prefix("pw-e37-").tempdir_in("/tmp").expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let top = top.as_path();
    let folder = top.join("home/Code/plain");
    for made in [top.join("root/state"), folder.clone()] {
        std::fs::create_dir_all(made).expect("folder");
    }
    std::fs::write(folder.join("notes.txt"), "plain\n").expect("file");
    // `claude` replays the fixture that the file `fixture` names, and
    // prints a version as the real one does.
    let claude = top.join("claude");
    let script = format!(
        "#!/bin/sh\nif [ \"$1\" = --version ]; then echo '9.9.9 (stand-in)'; exit 0; fi\n\
         exec python3 '{REPLAY}' --fixture \"$(cat '{top}/fixture')\" \"$@\"\n",
        top = top.display()
    );
    std::fs::write(&claude, script).expect("script");
    std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    std::fs::write(top.join("fixture"), "text").expect("fixture");
    let settings = format!("{{\"claude_path\": \"{}\"}}", claude.display());
    std::fs::write(top.join("root/state/settings.json"), settings).expect("settings");

    let mut reaper = Reaper(vec![start(top)]);
    wait_until("the engine answers", || tool(top, &["term", "list"]).status.success());

    // A project of a plain folder has one workspace. A chat in it.
    ok(top, &["project", "open", folder.to_str().expect("utf-8")]);
    let workspace = first_word(&ok(top, &["workspace", "list"]));
    assert!(ok(top, &["chat", "list"]).is_empty());
    let chat = ok(top, &["chat", "new", &workspace]).trim().to_string();
    let listed = ok(top, &["chat", "list"]);
    assert!(listed.starts_with(&chat) && listed.contains("exited"), "{listed}");
    let no_account = tool(top, &["chat", "new", &workspace, "--account", "z"]);
    assert!(!no_account.status.success());
    assert!(String::from_utf8_lossy(&no_account.stderr).contains("no claude account z"));

    // A prompt, and the answer of the fixture on the stream.
    let prompt = ok(top, &["chat", "send", &chat[..8], "Say ready"]).trim().to_string();
    let followed = ok(top, &["chat", "read", &chat, "--follow"]);
    assert!(
        followed.contains(&format!(
            "accepted  {prompt}  From the bastion command line, not from the app:  Say ready"
        )),
        "{followed}"
    );
    assert!(followed.contains("item_completed      assistant_text  ready"), "{followed}");
    let last = followed.lines().last().expect("lines");
    assert!(
        last.contains("turn_completed      completed") || last.contains("session_state       idle"),
        "the read ends with the turn: {followed}"
    );
    wait_until("the chat is idle", || ok(top, &["chat", "list"]).contains("idle"));
    let read = ok(top, &["chat", "read", &chat]);
    assert!(read.starts_with("     1  prompt"), "{read}");
    // The parts of an answer that streamed (number 0) are printed by
    // `--follow` only: they are not stored.
    let stored: String = followed
        .lines()
        .filter(|line| first_word(line) != "0")
        .map(|line| format!("{line}\n"))
        .collect();
    assert!(read.starts_with(stored.trim_end()), "the same lines again:\n{followed}\n{read}");
    let numbers: Vec<usize> = read.lines().map(|line| first_word(line).parse().expect("a number")).collect();
    assert_eq!(numbers, (1..=numbers.len()).collect::<Vec<_>>(), "no gap");
    assert!(ok(top, &["chat", "list"]).contains("Say ready"), "the title");
    // With no turn and nothing in the queue, `--follow` has nothing to wait for.
    assert_eq!(ok(top, &["chat", "read", &chat, "--follow"]), read);

    // `doctor`: the agent is found, and the journals read.
    let doctor = String::from_utf8(tool(top, &["doctor"]).stdout).expect("utf-8");
    let check = |name: &str| {
        doctor
            .lines()
            .find(|line| line.split_whitespace().nth(1) == Some(name))
            .unwrap_or_else(|| panic!("no line for {name}: {doctor}"))
    };
    assert!(
        check("claude").starts_with("ok ") && check("claude").ends_with("9.9.9 (stand-in)"),
        "{doctor}"
    );
    assert!(check("chats").starts_with("ok ") && check("chats").contains("1 chats"), "{doctor}");

    // The files of the root, with no command of the engine.
    assert_eq!(ok(top, &["chat", "raw", &chat]), "", "the fixture has no frame without a rule");
    let rebuilt = ok(top, &["chat", "rebuild-usage", &chat]);
    assert!(rebuilt.contains(&format!("{} events", numbers.len())), "{rebuilt}");
    let store = bastion_store::Store::open_read_only(&Paths::new(top.join("root")).store()).expect("the store");
    assert_eq!(store.usage_turns_of(&chat).expect("rows").len(), 1);
    drop(store);
    assert_eq!(ok(top, &["checkpoint", "list", &workspace]), "", "a plain folder has no checkpoint");
    let refused = tool(top, &["checkpoint", "restore", &workspace, "1"]);
    assert!(String::from_utf8_lossy(&refused.stderr).contains("a plain folder has no checkpoints"));
    ok(top, &["chat", "interrupt", &chat]);

    // An approval: allowed in one chat, denied in another.
    std::fs::write(top.join("fixture"), "allow").expect("fixture");
    let allowed = ok(top, &["chat", "new", &workspace]).trim().to_string();
    std::fs::write(top.join("fixture"), "deny").expect("fixture");
    let denied = ok(top, &["chat", "new", &workspace]).trim().to_string();
    for (chat, fixture) in [(&allowed, "allow"), (&denied, "deny")] {
        std::fs::write(top.join("fixture"), fixture).expect("fixture");
        ok(top, &["chat", "send", chat, "Write the file"]);
        wait_until("the approval request", || {
            line_of(&ok(top, &["chat", "read", chat]), "approval_requested").is_some()
        });
        let read = ok(top, &["chat", "read", chat]);
        let request = line_of(&read, "approval_requested").expect("the request")[2].to_string();
        assert!(ok(top, &["chat", "list"]).contains("requires_action   0 wait   1 to approve"));
        match fixture {
            "allow" => ok(top, &["chat", "allow", chat, &request]),
            _ => ok(top, &["chat", "deny", chat, &request, "Not this file."]),
        };
        let done = ok(top, &["chat", "read", chat, "--follow"]);
        let resolved = line_of(&done, "approval_resolved").expect("the answer");
        assert_eq!(
            resolved[2..],
            [
                request.as_str(),
                if fixture == "allow" { "allow_once" } else { "deny" },
                "by",
                "user"
            ]
        );
        wait_until("the end of the turn", || {
            line_of(&ok(top, &["chat", "read", chat]), "turn_completed").is_some()
        });
    }
    ok(top, &["chat", "stop", &denied]);
    let stopped = ok(top, &["chat", "read", &denied]);
    assert!(stopped.trim_end().ends_with("session_state       exited"), "{stopped}");
    assert!(line_of(&stopped, "session_exited").expect("the exit").contains(&"stopped"));

    // The planned stop of the engine ends the agent processes, and the
    // next engine shows the same chats.
    let engine = &mut reaper.0[0];
    assert!(
        Command::new("kill")
            .args(["-TERM", &engine.id().to_string()])
            .status()
            .expect("kill")
            .success()
    );
    assert!(engine.wait().expect("wait").success(), "the planned stop");
    reaper.0.push(start(top));
    wait_until("the engine answers again", || tool(top, &["term", "list"]).status.success());
    let after = ok(top, &["chat", "read", &chat]);
    assert!(
        after.starts_with(read.trim_end()),
        "the events of before, with their numbers:\n{after}"
    );
    assert!(
        line_of(&after, "session_exited").expect("the exit").contains(&"engine_stop"),
        "{after}"
    );
    let listed = ok(top, &["chat", "list"]);
    assert_eq!(listed.lines().count(), 3);
    assert!(listed.lines().all(|line| line.contains("exited")), "{listed}");
}

/// `chat read --follow` stays on a turn that is silent for longer than the
/// engine waits for a client (`PING_TIMEOUT`, 25 s): the tool pings while
/// it waits. Before, the engine closed the connection after 25 s of a
/// silent turn (found by the writer of card E48, 13 Nov).
#[test]
fn lead_follow_stays_on_a_turn_that_is_silent_for_30_seconds() {
    let dir = tempfile::Builder::new().prefix("pw-e37-").tempdir_in("/tmp").expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    let top = top.as_path();
    let folder = top.join("home/Code/plain");
    for made in [top.join("root/state"), folder.clone()] {
        std::fs::create_dir_all(made).expect("folder");
    }
    // `claude` says nothing for 30 s, then replays the fixture `text`. The
    // limit probe (`-p`) answers at once.
    let claude = top.join("claude");
    let script = format!(
        "#!/bin/sh\nif [ \"$1\" = --version ]; then echo '9.9.9 (stand-in)'; exit 0; fi\n\
         case \" $* \" in *' -p '*) ;; *) sleep 30;; esac\n\
         exec python3 '{REPLAY}' --fixture text \"$@\"\n"
    );
    std::fs::write(&claude, script).expect("script");
    std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    let settings = format!("{{\"claude_path\": \"{}\"}}", claude.display());
    std::fs::write(top.join("root/state/settings.json"), settings).expect("settings");

    let _reaper = Reaper(vec![start(top)]);
    wait_until("the engine answers", || tool(top, &["term", "list"]).status.success());
    ok(top, &["project", "open", folder.to_str().expect("utf-8")]);
    let workspace = first_word(&ok(top, &["workspace", "list"]));
    let chat = ok(top, &["chat", "new", &workspace]).trim().to_string();
    ok(top, &["chat", "send", &chat, "Say ready"]);
    let followed = ok(top, &["chat", "read", &chat, "--follow"]);
    assert!(followed.contains("item_completed      assistant_text  ready"), "{followed}");
}
