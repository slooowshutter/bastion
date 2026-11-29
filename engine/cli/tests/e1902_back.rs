//! Card E1902 (CONTRACTS-8.md 5.6): an update of a host keeps the engine
//! that it replaces, and `back` puts it back.
//!
//! - `deploy/machine.sh` in the modes `install` and `back`, run for real by
//!   `/bin/sh -s` (and `/bin/dash -s` when this Mac has it) in a temp root,
//!   with fakes for `uname`, `launchctl`, `systemctl`, `codesign` and
//!   `sleep`, and small programs in `<root>/bin/` that say which engine they
//!   are.
//! - `bastion machine back` (`back_with`) against the fake machine of
//!   `support/machine_fakes.rs`.
//! - `deploy/deploy-host.sh --back`: dry runs for an SSH host, and a real
//!   run of `--back --local --test` with a temp `HOME` and a fake
//!   `launchctl` first on the PATH. No real host, no real launchd job.

#[path = "support/machine_fakes.rs"]
mod machine_fakes;

use std::io::Write;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use bastion_cli::machine_install::back_with;
use bastion_cli::machine_ssh::{MachineArgs, SCRIPT};
use machine_fakes::{FakeMachine, NAME, repo, temp};

/// The names of CONTRACTS-8.md 4.2, in their order.
const NAMES: [&str; 15] = [
    "PW_MODE",
    "PW_ROOT",
    "PW_PORT",
    "PW_SUFFIX",
    "PW_TEST",
    "PW_IN_ROOT",
    "PW_PATH",
    "PW_BUILD",
    "PW_NOW",
    "PW_NAME",
    "PW_TURN_TRIES",
    "PW_TURN_STEP",
    "PW_JOB_TRIES",
    "PW_ENGINE_TRIES",
    "PW_KEEPER_PAUSE",
];

const ENGINE: &str = "com.marclamy.bastion.engine.e1902";
const KEEPER: &str = "com.marclamy.bastion.keeper.e1902";
const UNIT_ENGINE: &str = "bastion-engine-e1902.service";
const UNIT_KEEPER: &str = "bastion-keeper-e1902.service";

/// What the script prints after it started an engine that answers.
const STARTED: [&str; 4] = ["check ok engine", "check ok keeper", "step started", "end ok"];

/// One program for every fake: its name is the last part of `$0`. It
/// writes `<name> <arguments>` to `$E1902_CALLS` and answers from
/// `$E1902_CONTROL`, as the fakes of card E802 do. Its status is the one of
/// the last command of its case: `launchctl print` fails for a job that is
/// not loaded.
const FAKE: &str = r#"#!/bin/sh
control=$E1902_CONTROL
name=${0##*/}
printf '%s\n' "$name $*" >> "$E1902_CALLS"
case $name in
uname)
    case "$1" in
    -s) /bin/cat "$control/uname-s" ;;
    -m) echo arm64 ;;
    esac ;;
launchctl)
    case "$1" in
    print) [ -e "$control/jobs/${2##*/}" ] ;;
    bootout) [ -e "$control/jobs/${2##*/}" ] || exit 3; /bin/rm -f "$control/jobs/${2##*/}" ;;
    bootstrap)
        [ -f "$3" ] || exit 5
        label=${3##*/}
        : > "$control/jobs/${label%.plist}" ;;
    esac ;;
systemctl)
    case "$2" in
    is-active) [ -e "$control/units/$4" ] ;;
    start | restart) : > "$control/units/$3" ;;
    esac ;;
loginctl) echo yes ;;
esac
"#;

/// A program of an engine, `<who>-<name>` in the calls: `--build` prints
/// `<who>-build`, `chat list` prints the file `chats` of the control
/// folder, `doctor` says that the engine and its Keeper answer.
fn engine_program(who: &str, name: &str) -> String {
    format!(
        r#"#!/bin/sh
printf '%s\n' "{who}-{name} $*" >> "$E1902_CALLS"
case "$1" in
--build) echo {who}-build ;;
--root)
    case "$3" in
    chat) /bin/cat "$E1902_CONTROL/chats" 2> /dev/null ;;
    doctor) printf 'ok   engine          the engine answers a ping; build {who}-build\nok   keeper          the Keeper holds 0 descriptors\n' ;;
    esac ;;
esac
exit 0
"#
    )
}

fn executable(path: &Path, text: &str) {
    std::fs::write(path, text).expect("write a program");
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).expect("mode");
}

fn read(path: &Path) -> String {
    std::fs::read_to_string(path).unwrap_or_else(|error| format!("<{}: {error}>", path.display()))
}

/// Which engine a program of `bin/` is.
fn who(path: &Path) -> String {
    let text = read(path);
    let line = text.lines().nth(1).unwrap_or_default();
    line.split('"')
        .nth(1)
        .and_then(|said| said.split('-').next())
        .unwrap_or_default()
        .to_string()
}

fn shells() -> Vec<&'static str> {
    ["/bin/sh", "/bin/dash"]
        .into_iter()
        .filter(|shell| Path::new(shell).exists())
        .collect()
}

/// A machine for the script: a temp folder with the fakes, a home, a root
/// of the user, and a control folder.
struct World {
    _dir: tempfile::TempDir,
    fakes: PathBuf,
    root: PathBuf,
    home: PathBuf,
    control: PathBuf,
    calls: PathBuf,
}

impl World {
    fn new(linux: bool) -> World {
        let dir = temp();
        let top = dir.path().to_path_buf();
        let (fakes, root, home, control) = (top.join("fakes"), top.join("root"), top.join("home"), top.join("control"));
        for folder in [&fakes, &home, &control.join("jobs"), &control.join("units"), &root.join("bin")] {
            std::fs::create_dir_all(folder).expect("a folder");
        }
        std::fs::create_dir_all(root.join("state/tmp/install")).expect("the staging folder");
        std::fs::set_permissions(root.join("state"), std::fs::Permissions::from_mode(0o700)).expect("mode");
        std::fs::write(control.join("uname-s"), if linux { "Linux\n" } else { "Darwin\n" }).expect("uname");
        let fake = fakes.join("fake");
        executable(&fake, FAKE);
        for name in ["uname", "launchctl", "systemctl", "loginctl", "codesign", "sleep"] {
            std::os::unix::fs::symlink(&fake, fakes.join(name)).expect("a fake");
        }
        for name in [
            "id", "sed", "awk", "grep", "mv", "mkdir", "chmod", "rm", "cp", "cat", "dirname", "head", "tr",
        ] {
            let real = ["/bin", "/usr/bin"]
                .iter()
                .map(|folder| Path::new(folder).join(name))
                .find(|path| path.exists())
                .unwrap_or_else(|| panic!("{name} is not in /bin or /usr/bin"));
            std::os::unix::fs::symlink(real, fakes.join(name)).expect("a real program");
        }
        World {
            calls: top.join("calls"),
            _dir: dir,
            fakes,
            root,
            home,
            control,
        }
    }

    fn bin(&self, name: &str) -> PathBuf {
        self.root.join("bin").join(name)
    }

    /// The two programs of the engine `who` at `bin/<name><suffix>`.
    fn programs(&self, who: &str, suffix: &str) {
        for name in ["bastiond", "bastion"] {
            executable(&self.bin(&format!("{name}{suffix}")), &engine_program(who, name));
        }
    }

    /// What the copy of an install stages: the programs of `who` and the
    /// two service files of a Mac.
    fn stage(&self, who: &str) {
        let staged = self.root.join("state/tmp/install");
        for name in ["bastiond", "bastion"] {
            executable(&staged.join(name), &engine_program(who, name));
        }
        std::fs::write(staged.join("engine.plist"), "<plist/>\n").expect("a plist");
        std::fs::write(staged.join("keeper.plist"), "<plist/>\n").expect("a plist");
    }

    fn calls(&self) -> Vec<String> {
        read(&self.calls).lines().map(str::to_string).collect()
    }

    fn clear_calls(&self) {
        std::fs::write(&self.calls, "").expect("clear");
    }

    /// The calls of the programs whose name is one of `names`.
    fn calls_of(&self, names: &[&str]) -> Vec<String> {
        self.calls()
            .into_iter()
            .filter(|call| names.contains(&call.split(' ').next().unwrap_or_default()))
            .collect()
    }

    /// Runs the script in `mode`; the lines it printed and its status.
    fn run(&self, shell: &str, mode: &str, build: &str, values: &[(&str, &str)]) -> (Vec<String>, Option<i32>) {
        let root = self.root.to_str().expect("utf-8");
        let fakes = self.fakes.to_str().expect("utf-8");
        let defaults = [
            mode, root, "48190", "e1902", "1", "1", fakes, build, "0", "", "2", "5", "3", "3", "2",
        ];
        let mut input = String::new();
        for (name, default) in NAMES.iter().zip(defaults) {
            let value = values.iter().find(|(given, _)| given == name).map_or(default, |(_, value)| *value);
            input.push_str(&format!("{name}='{}'\n", value.replace('\'', r"'\''")));
        }
        input.push_str(SCRIPT);
        let mut child = Command::new(shell)
            .arg("-s")
            .env_clear()
            .env("HOME", &self.home)
            .env("PATH", &self.fakes)
            .env("E1902_CALLS", &self.calls)
            .env("E1902_CONTROL", &self.control)
            .current_dir(&self.home)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("the shell starts");
        child
            .stdin
            .take()
            .expect("stdin")
            .write_all(input.as_bytes())
            .expect("the script is written");
        let output = child.wait_with_output().expect("the shell ends");
        let lines = String::from_utf8_lossy(&output.stdout).lines().map(str::to_string).collect();
        (lines, output.status.code())
    }
}

/// An install of `new` over the engine `old`, as it is on a Mac: the old
/// engine runs, its Keeper too.
fn installed(shell: &str, linux: bool) -> World {
    let world = World::new(linux);
    world.programs("old", "");
    world.stage("new");
    std::fs::write(world.control.join(format!("jobs/{ENGINE}")), "").expect("a job");
    std::fs::write(world.control.join(format!("jobs/{KEEPER}")), "").expect("a job");
    let (lines, status) = world.run(shell, "install", "new-build", &[]);
    assert_eq!(status, Some(0), "{lines:?}");
    assert_eq!(lines.last().map(String::as_str), Some("end ok"), "{lines:?}");
    world.clear_calls();
    world
}

#[test]
fn e1902_an_install_keeps_the_engine_it_replaces() {
    for shell in shells() {
        let world = installed(shell, false);
        for name in ["bastiond", "bastion"] {
            assert_eq!(who(&world.bin(name)), "new", "{shell}: {name}");
            assert_eq!(who(&world.bin(&format!("{name}.prev"))), "old", "{shell}: {name}.prev");
        }

        // The same build again keeps the engine before it, not a copy of itself.
        world.stage("new");
        let (lines, status) = world.run(shell, "install", "new-build", &[]);
        assert_eq!(status, Some(0), "{shell}: {lines:?}");
        assert_eq!(who(&world.bin("bastiond")), "new", "{shell}");
        assert_eq!(
            who(&world.bin("bastiond.prev")),
            "old",
            "{shell}: the same build replaced the previous one"
        );

        // A first install has nothing to keep.
        let world = World::new(false);
        world.stage("new");
        let (lines, status) = world.run(shell, "install", "new-build", &[]);
        assert_eq!(status, Some(0), "{shell}: {lines:?}");
        assert!(!world.bin("bastiond.prev").exists(), "{shell}");
    }
}

#[test]
fn e1902_back_puts_the_previous_engine_back_and_starts_it() {
    for shell in shells() {
        let world = installed(shell, false);
        let (lines, status) = world.run(shell, "back", "", &[]);
        assert_eq!(status, Some(0), "{shell}: {lines:?}");
        let mut expected = vec!["step programs", "step services"];
        expected.extend(STARTED);
        assert_eq!(lines, expected, "{shell}");
        for name in ["bastiond", "bastion"] {
            assert_eq!(who(&world.bin(name)), "old", "{shell}: {name}");
            assert_eq!(who(&world.bin(&format!("{name}.prev"))), "new", "{shell}: {name}.prev");
            assert!(!world.bin(&format!("{name}.back")).exists(), "{shell}");
        }
        // The tool of now asks for the turns, the engine starts again, the
        // Keeper that runs is left alone, the old tool checks the old engine.
        let root = world.root.to_str().expect("utf-8");
        let services = world.root.join("state/services");
        let services = services.to_str().expect("utf-8");
        let uid = String::from_utf8(Command::new("/usr/bin/id").arg("-u").output().expect("id").stdout).expect("utf-8");
        let uid = uid.trim();
        let calls = world.calls();
        let at = |call: &str| {
            calls
                .iter()
                .position(|line| line == call)
                .unwrap_or_else(|| panic!("{shell}: no call {call:?} in {calls:#?}"))
        };
        let order = [
            at(&format!("new-bastion --root {root} chat list")),
            at(&format!("launchctl bootout gui/{uid}/{ENGINE}")),
            at(&format!("launchctl bootstrap gui/{uid} {services}/{ENGINE}.plist")),
            at(&format!("old-bastion --root {root} doctor")),
        ];
        assert!(order.windows(2).all(|pair| pair[0] < pair[1]), "{shell}: {calls:#?}");
        assert!(
            !calls
                .iter()
                .any(|call| call.contains(&format!("bootstrap gui/{uid} {services}/{KEEPER}"))),
            "{shell}"
        );

        // A second back goes forward again.
        let (lines, status) = world.run(shell, "back", "", &[]);
        assert_eq!(status, Some(0), "{shell}: {lines:?}");
        assert_eq!(who(&world.bin("bastiond")), "new", "{shell}");
        assert_eq!(who(&world.bin("bastiond.prev")), "old", "{shell}");
    }
}

#[test]
fn e1902_back_with_no_previous_engine_is_refused_and_changes_nothing() {
    for shell in shells() {
        let world = World::new(false);
        world.programs("new", "");
        let (lines, status) = world.run(shell, "back", "", &[]);
        assert_eq!(lines, ["fail no_previous"], "{shell}");
        assert_eq!(status, Some(1), "{shell}");
        assert_eq!(who(&world.bin("bastiond")), "new", "{shell}");
        assert!(
            world.calls_of(&["launchctl", "new-bastion", "systemctl"]).is_empty(),
            "{shell}: {:?}",
            world.calls()
        );

        // Half a previous engine is none.
        executable(&world.bin("bastiond.prev"), &engine_program("old", "bastiond"));
        let (lines, _) = world.run(shell, "back", "", &[]);
        assert_eq!(lines, ["fail no_previous"], "{shell}");
        assert_eq!(who(&world.bin("bastiond.prev")), "old", "{shell}");
    }
}

#[test]
fn e1902_back_waits_for_turns_as_an_install() {
    for shell in shells() {
        let world = installed(shell, false);
        std::fs::write(world.control.join("chats"), "c1  running  0 wait  0 to approve  ws  a chat\n").expect("chats");
        let (lines, status) = world.run(shell, "back", "", &[]);
        assert_eq!(lines, ["wait 1", "wait 1", "fail turns"], "{shell}");
        assert_eq!(status, Some(1), "{shell}");
        assert_eq!(who(&world.bin("bastiond")), "new", "{shell}: the programs moved");
        assert!(world.calls_of(&["launchctl"]).is_empty(), "{shell}");

        // --now does not ask.
        let (lines, status) = world.run(shell, "back", "", &[("PW_NOW", "1")]);
        assert_eq!(status, Some(0), "{shell}: {lines:?}");
        assert_eq!(who(&world.bin("bastiond")), "old", "{shell}");
    }
}

#[test]
fn e1902_back_on_linux_restarts_the_engine_unit() {
    for shell in shells() {
        let world = World::new(true);
        world.programs("new", "");
        world.programs("old", ".prev");
        std::fs::write(world.control.join(format!("units/{UNIT_KEEPER}")), "").expect("the Keeper runs");
        let (lines, status) = world.run(shell, "back", "", &[]);
        assert_eq!(status, Some(0), "{shell}: {lines:?}");
        assert_eq!(
            world.calls_of(&["systemctl", "launchctl"]),
            [
                format!("systemctl --user is-active --quiet {UNIT_KEEPER}"),
                format!("systemctl --user restart {UNIT_ENGINE}"),
            ],
            "{shell}"
        );
        assert_eq!(who(&world.bin("bastion")), "old", "{shell}");
    }
}

/// A previous engine that does not run here: its `--build` prints nothing
/// and fails, as a program of another machine would.
const BROKEN: &str = "#!/bin/sh\nprintf '%s\\n' \"broken-bastiond $*\" >> \"$E1902_CALLS\"\nexit 1\n";

/// Puts first on the PATH (`fakes`) a `mv` that fails once, for the source
/// `source`, and else is the real one.
fn failing_mv(fakes: &Path, control: &Path, source: &Path) {
    let real = ["/bin/mv", "/usr/bin/mv"]
        .into_iter()
        .find(|path| Path::new(path).exists())
        .expect("mv");
    std::fs::write(control.join("mv-fails"), source.to_str().expect("utf-8")).expect("the failing source");
    let at = fakes.join("mv");
    // The fake of the script is a link to the real program: never write through it.
    if at.symlink_metadata().is_ok() {
        std::fs::remove_file(&at).expect("the link");
    }
    executable(
        &at,
        &format!(
            r#"#!/bin/sh
if [ "$2" = "$(/bin/cat "$E1902_CONTROL/mv-fails" 2> /dev/null)" ]; then
    /bin/rm -f "$E1902_CONTROL/mv-fails"
    exit 1
fi
exec {real} "$@"
"#
        ),
    );
}

/// Review fix: a previous engine whose `--build` fails is no previous
/// engine. Refused before the wait for turns, and nothing moves.
#[test]
fn e1902_back_to_a_previous_engine_that_does_not_run_is_refused() {
    for shell in shells() {
        let world = installed(shell, false);
        executable(&world.bin("bastiond.prev"), BROKEN);
        let (lines, status) = world.run(shell, "back", "", &[]);
        assert_eq!(lines, ["fail no_previous"], "{shell}");
        assert_eq!(status, Some(1), "{shell}");
        for name in ["bastiond", "bastion"] {
            assert_eq!(who(&world.bin(name)), "new", "{shell}: {name}");
        }
        assert_eq!(who(&world.bin("bastiond.prev")), "broken", "{shell}");
        assert_eq!(who(&world.bin("bastion.prev")), "old", "{shell}");
        assert!(
            world.calls_of(&["launchctl", "systemctl", "new-bastion"]).is_empty(),
            "{shell}: {:?}",
            world.calls()
        );
    }
}

/// Review fix: the two programs trade as a pair. When a move of `bastion`
/// fails, at any of its three steps, `bastiond` trades back: the engine and
/// its tool stay of one build, no `.back` stays, and nothing starts.
#[test]
fn e1902_back_that_cannot_move_the_tool_puts_the_engine_back() {
    for shell in shells() {
        for fails in ["bastion.prev", "bastion", "bastion.back"] {
            let world = installed(shell, false);
            failing_mv(&world.fakes, &world.control, &world.bin(fails));
            let (lines, status) = world.run(shell, "back", "", &[]);
            assert_eq!(lines.last().map(String::as_str), Some("fail program"), "{shell} {fails}: {lines:?}");
            assert_eq!(status, Some(1), "{shell} {fails}");
            assert!(!world.control.join("mv-fails").exists(), "{shell} {fails}: the move never failed");
            for name in ["bastiond", "bastion"] {
                assert_eq!(who(&world.bin(name)), "new", "{shell} {fails}: {name}");
                assert_eq!(who(&world.bin(&format!("{name}.prev"))), "old", "{shell} {fails}: {name}.prev");
                assert!(!world.bin(&format!("{name}.back")).exists(), "{shell} {fails}: {name}.back");
            }
            assert!(world.calls_of(&["launchctl", "systemctl"]).is_empty(), "{shell} {fails}");
        }
    }
}

/// 5.6: `bastion machine back` runs the script in the mode `back` as one
/// step, passes `--now`, and turns the words of the mode into its texts.
#[tokio::test]
async fn e1902_the_tool_runs_the_mode_back() {
    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    let args = MachineArgs {
        ssh_name: NAME.into(),
        root: Some("/tmp/pw-e1902".into()),
        port: Some(48190),
        label_suffix: Some("e1902".into()),
        ssh_config: None,
    };
    let lines_of = |out: &[u8]| -> Vec<serde_json::Value> {
        String::from_utf8_lossy(out)
            .lines()
            .map(|line| serde_json::from_str(line).expect("a JSON line"))
            .collect()
    };

    fake.reply(
        "back",
        &[
            "step programs".to_string(),
            "step services".into(),
            "step started".into(),
            "end ok".into(),
        ],
    );
    let (mut out, mut log) = (Vec::new(), Vec::new());
    assert!(back_with(&fake.programs, &args, true, &mut out, &mut log).await);
    let lines = lines_of(&out);
    assert_eq!(lines.len(), 2, "{lines:?}");
    assert_eq!((lines[0]["name"].as_str(), lines[0]["state"].as_str()), (Some("back"), Some("run")));
    assert_eq!((lines[1]["name"].as_str(), lines[1]["state"].as_str()), (Some("back"), Some("ok")));
    assert_eq!(fake.order(), ["ssh back"]);
    let stdin = String::from_utf8(fake.ssh_stdin(1)).expect("utf-8");
    for line in [
        "PW_MODE='back'",
        "PW_NOW='1'",
        "PW_ROOT='/tmp/pw-e1902'",
        "PW_SUFFIX='e1902'",
        "PW_BUILD=''",
    ] {
        assert!(stdin.lines().any(|l| l == line), "{line} in {stdin}");
    }
    assert!(stdin.ends_with(SCRIPT));

    for (word, text) in [
        ("no_previous", format!("There is no previous engine on {NAME} to go back to.")),
        (
            "turns",
            format!("A chat of {NAME} still runs a turn. Go back again with --now to stop it."),
        ),
        (
            "program",
            format!("The programs could not be put into /tmp/pw-e1902/bin on {NAME}."),
        ),
    ] {
        fake.reply("back", &[format!("fail {word}")]);
        fake.status("back", 1);
        let (mut out, mut log) = (Vec::new(), Vec::new());
        assert!(!back_with(&fake.programs, &args, false, &mut out, &mut log).await);
        let lines = lines_of(&out);
        let last = lines.last().expect("a line");
        assert_eq!(last["state"], "fail", "{word}");
        assert_eq!(last["text"], text.as_str(), "{word}");
    }
}

fn deploy(args: &[&str], envs: &[(&str, &Path)]) -> (Option<i32>, String, String) {
    let mut command = Command::new("/bin/bash");
    command.arg(repo().join("deploy/deploy-host.sh")).args(args);
    for (name, value) in envs {
        command.env(name, value);
    }
    let output = command.output().expect("bash runs");
    (
        output.status.code(),
        String::from_utf8_lossy(&output.stdout).to_string(),
        String::from_utf8_lossy(&output.stderr).to_string(),
    )
}

fn steps(out: &str) -> Vec<String> {
    out.lines().filter_map(|line| line.strip_prefix("+ ")).map(str::to_string).collect()
}

/// 5.6: for an SSH host, `--back` is one line of the tool, and nothing is
/// built.
#[test]
fn e1902_deploy_back_of_a_host_is_the_tool_line() {
    let (status, out, stderr) = deploy(&["--dry-run", "--back", "build-box"], &[]);
    assert_eq!(status, Some(0), "{stderr}");
    let all = steps(&out);
    assert!(!all.iter().any(|step| step.contains("cargo build")), "{out}");
    let line = all
        .iter()
        .find(|step| step.contains(" machine back build-box"))
        .unwrap_or_else(|| panic!("no tool line in {out}"));
    let words: Vec<&str> = line.split_whitespace().collect();
    assert!(words[0].ends_with("/bastion"), "{line}");
    assert_eq!(words[1..], ["machine", "back", "build-box"], "{line}");
    assert!(
        !all.iter().any(|step| step.starts_with("ssh ") || step.starts_with("scp ")),
        "{out}"
    );

    let (status, out, _) = deploy(&["--dry-run", "--test", "--now", "--back", "build-box"], &[]);
    assert_eq!(status, Some(0));
    let line = steps(&out)
        .into_iter()
        .find(|step| step.contains(" machine back build-box"))
        .expect("the tool line");
    assert!(
        line.ends_with(" machine back build-box --now --root /opt/bastion-test --port 7434 --label-suffix test"),
        "{line}"
    );

    for args in [
        ["--dry-run", "--back", "--remove", "build-box"].as_slice(),
        ["--dry-run", "--back", "--token", "phone", "build-box"].as_slice(),
    ] {
        let (status, _, stderr) = deploy(args, &[]);
        assert_eq!(status, Some(2), "{args:?}: {stderr}");
    }
}

/// The local root of `--local --test` under a temp `HOME`, with the fake
/// `launchctl` first on the PATH: it writes its calls and answers `print`
/// with "not loaded".
struct LocalHost {
    _dir: tempfile::TempDir,
    home: PathBuf,
    root: PathBuf,
    path: PathBuf,
    calls: PathBuf,
    control: PathBuf,
}

impl LocalHost {
    fn new() -> LocalHost {
        let dir = temp();
        let top = dir.path().to_path_buf();
        let (home, fakes, control) = (top.join("home"), top.join("fakes"), top.join("control"));
        let root = home.join(".bastion-test");
        for folder in [&fakes, &root.join("bin"), &control.join("jobs")] {
            std::fs::create_dir_all(folder).expect("a folder");
        }
        executable(&fakes.join("launchctl"), FAKE);
        let path = std::env::join_paths([
            fakes.as_path(),
            Path::new("/usr/bin"),
            Path::new("/bin"),
            Path::new("/usr/sbin"),
            Path::new("/sbin"),
        ])
        .expect("a PATH");
        LocalHost {
            calls: top.join("calls"),
            _dir: dir,
            home,
            root,
            path: PathBuf::from(path),
            control,
        }
    }

    fn programs(&self, who: &str, suffix: &str) {
        for name in ["bastiond", "bastion"] {
            executable(&self.root.join(format!("bin/{name}{suffix}")), &engine_program(who, name));
        }
    }

    fn deploy(&self, args: &[&str]) -> (Option<i32>, String, String) {
        deploy(
            args,
            &[
                ("HOME", &self.home),
                ("PATH", &self.path),
                ("E1902_CALLS", &self.calls),
                ("E1902_CONTROL", &self.control),
            ],
        )
    }

    fn launchctl(&self) -> Vec<String> {
        read(&self.calls)
            .lines()
            .filter(|line| line.starts_with("launchctl "))
            .map(str::to_string)
            .collect()
    }
}

/// 5.6: `deploy-host.sh --back --local` for real, under a temp `HOME`: the
/// two engines trade places, the job starts again, and the old tool checks
/// the old engine. A second `--back` goes forward again.
#[test]
fn e1902_deploy_back_local_puts_the_previous_engine_back() {
    let host = LocalHost::new();
    host.programs("new", "");
    host.programs("old", ".prev");

    let (status, out, stderr) = host.deploy(&["--test", "--back", "--local"]);
    assert_eq!(status, Some(0), "{out}\n{stderr}");
    for name in ["bastiond", "bastion"] {
        assert_eq!(who(&host.root.join(format!("bin/{name}"))), "old", "{name}");
        assert_eq!(who(&host.root.join(format!("bin/{name}.prev"))), "new", "{name}.prev");
    }
    let launchctl = host.launchctl();
    let label = "com.marclamy.bastion.engine.test";
    let bootout = launchctl
        .iter()
        .position(|call| call.starts_with("launchctl bootout ") && call.ends_with(label));
    let bootstrap = launchctl
        .iter()
        .position(|call| call.starts_with("launchctl bootstrap ") && call.ends_with(&format!("{label}.plist")));
    assert!(matches!((bootout, bootstrap), (Some(a), Some(b)) if a < b), "{launchctl:#?}");
    let calls = read(&host.calls);
    assert!(calls.contains("old-bastion --root"), "the old tool checks the old engine: {calls}");
    assert!(out.contains("the Keeper holds"), "{out}");
    assert!(
        host.home.join(format!("Library/LaunchAgents/{label}.plist")).exists(),
        "the LaunchAgent file is written in the temp home"
    );

    let (status, out, stderr) = host.deploy(&["--test", "--back", "--local"]);
    assert_eq!(status, Some(0), "{out}\n{stderr}");
    assert_eq!(who(&host.root.join("bin/bastiond")), "new");
}

#[test]
fn e1902_deploy_back_local_with_no_previous_engine_is_refused() {
    let host = LocalHost::new();
    host.programs("new", "");
    for args in [
        ["--test", "--back", "--local"].as_slice(),
        ["--dry-run", "--test", "--back", "--local"].as_slice(),
    ] {
        let (status, out, stderr) = host.deploy(args);
        assert_eq!(status, Some(1), "{args:?}: {out}");
        assert!(
            stderr.contains("there is no previous engine to go back to") && stderr.contains("bastiond.prev is missing"),
            "{stderr}"
        );
        assert!(steps(&out).is_empty(), "{out}");
    }
    assert!(host.launchctl().is_empty());
    assert_eq!(who(&host.root.join("bin/bastiond")), "new");
}

/// 5.6 for `--local`: a deploy over another build keeps it as `.prev`
/// before the new files take the fixed paths; over the same build it keeps
/// nothing. Seen in the dry run, which runs `bastiond --build` only.
#[test]
fn e1902_deploy_local_keeps_the_engine_of_another_build() {
    let build = Command::new("git")
        .args(["-C", repo().to_str().expect("utf-8"), "rev-parse", "--short=12", "HEAD"])
        .output()
        .expect("git");
    let build = String::from_utf8(build.stdout).expect("utf-8").trim().to_string();
    let host = LocalHost::new();
    host.programs("old", "");
    let bin = host.root.join("bin");
    let bin = bin.to_str().expect("utf-8");

    let (status, out, stderr) = host.deploy(&["--dry-run", "--test", "--local"]);
    assert_eq!(status, Some(0), "{stderr}");
    let all = steps(&out);
    let at = |step: &str| {
        all.iter()
            .position(|line| line == step)
            .unwrap_or_else(|| panic!("no step {step:?} in {out}"))
    };
    let keep = at(&format!("mv -f {bin}/bastiond {bin}/bastiond.prev"));
    at(&format!("mv -f {bin}/bastion {bin}/bastion.prev"));
    let replace = at(&format!("mv -f {bin}/bastiond.new {bin}/bastiond"));
    assert!(keep < replace, "{out}");

    // The installed engine is of the build of this commit: nothing is kept.
    executable(&host.root.join("bin/bastiond"), &format!("#!/bin/sh\necho {build}\n"));
    let (status, out, stderr) = host.deploy(&["--dry-run", "--test", "--local"]);
    assert_eq!(status, Some(0), "{stderr}");
    assert!(!out.contains(".prev"), "{out}");
}

/// `ENGINES_KEPT` is 1, and the scripts hold it in the name `.prev`.
#[test]
fn e1902_one_previous_engine_in_the_scripts() {
    assert_eq!(bastion_core::limits::ENGINES_KEPT, 1);
    for script in ["deploy/machine.sh", "deploy/deploy-host.sh"] {
        let text = read(&repo().join(script));
        assert!(text.contains("bastiond.prev") && text.contains("bastion.prev"), "{script}");
        assert!(text.contains("ENGINES_KEPT") || text.contains("CONTRACTS-8.md 5.6"), "{script}");
    }
}

/// Review fix, for `deploy-host.sh --back --local`: a previous engine that
/// does not run is refused, in a dry run too; and when a move of `bastion`
/// fails, `bastiond` trades back, so the pair stays of one build.
#[test]
fn e1902_deploy_back_local_refuses_an_engine_that_does_not_run_and_trades_as_a_pair() {
    let host = LocalHost::new();
    host.programs("new", "");
    host.programs("old", ".prev");
    executable(&host.root.join("bin/bastiond.prev"), BROKEN);
    for args in [
        ["--test", "--back", "--local"].as_slice(),
        ["--dry-run", "--test", "--back", "--local"].as_slice(),
    ] {
        let (status, out, stderr) = host.deploy(args);
        assert_eq!(status, Some(1), "{args:?}: {out}");
        assert!(stderr.contains("the previous engine does not run"), "{stderr}");
        assert!(steps(&out).is_empty(), "{out}");
    }
    assert!(host.launchctl().is_empty());
    assert_eq!(who(&host.root.join("bin/bastiond")), "new");

    for fails in ["bastion.prev", "bastion", "bastion.back"] {
        let host = LocalHost::new();
        host.programs("new", "");
        host.programs("old", ".prev");
        failing_mv(
            &host._dir.path().join("fakes"),
            &host.control,
            &host.root.join(format!("bin/{fails}")),
        );
        let (status, out, stderr) = host.deploy(&["--test", "--back", "--local"]);
        assert_eq!(status, Some(1), "{fails}: {out}\n{stderr}");
        assert!(
            stderr.contains("the programs could not be put back: nothing changed"),
            "{fails}: {stderr}"
        );
        assert!(!host.control.join("mv-fails").exists(), "{fails}: the move never failed");
        for name in ["bastiond", "bastion"] {
            assert_eq!(who(&host.root.join(format!("bin/{name}"))), "new", "{fails}: {name}");
            assert_eq!(who(&host.root.join(format!("bin/{name}.prev"))), "old", "{fails}: {name}.prev");
            assert!(!host.root.join(format!("bin/{name}.back")).exists(), "{fails}: {name}.back");
        }
        assert!(host.launchctl().is_empty(), "{fails}");
    }
}
