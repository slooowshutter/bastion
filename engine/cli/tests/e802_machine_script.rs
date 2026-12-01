//! Acceptance tests of card E802: `deploy/machine.sh`, the script of
//! `bastion machine` (CONTRACTS-8.md 4.3), run as a child process.
//!
//! Each test runs the script with `/bin/sh -s`, and again with `/bin/dash -s`
//! when this Mac has it. Its standard input is the 15 `PW_` lines of 4.2,
//! written here with plain values (the tool's own `assignments` is card
//! E801a's), then the script. The shell gets `PATH=<fakes>` and nothing
//! else, and `PW_PATH` names the fakes too, so a fake `uname` makes this
//! Mac look like a Mac or like Linux, and a fake that is missing fails the
//! test: it never runs the real program. A run on the Mac uses only test
//! labels, never the stable ones. The fakes are one program, linked under each
//! name (`FAKE`): it appends `<name> <arguments>` to the file `calls` of
//! the test, one call a line, and answers from its folder `control`. No
//! fake runs the real program, and the fake `sudo` never runs its
//! arguments. `sleep` is a fake too: a wait is counted, never waited.
//! `HOME` and the root are temp folders under `/tmp`; `id`, `df`, `sed`,
//! `awk`, `mkdir`, `cp`, `mv` and the other programs of `REAL` are the real
//! ones, linked into the fakes folder.
#![cfg(unix)]

use std::fs;
use std::io::Write;
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{OnceLock, mpsc};
use std::time::Duration;

/// The script, as the tool embeds it (`machine_ssh::SCRIPT`).
const SCRIPT: &str = include_str!("../../../deploy/machine.sh");

/// The names of 4.2, in their order.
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

/// The build string of the tool (`PW_BUILD`).
const BUILD: &str = "e802-build";
/// The build of the programs that an older install left in `<root>/bin/`
/// (the fake `bastiond` prints it when no other build is given).
const OLD_BUILD: &str = "e802-old";

/// The labels and units of a test install with the suffix `e802` (5.3).
const ENGINE: &str = "com.marclamy.bastion.engine.e802";
const KEEPER: &str = "com.marclamy.bastion.keeper.e802";
const UNIT_ENGINE: &str = "bastion-engine-e802.service";
const UNIT_KEEPER: &str = "bastion-keeper-e802.service";

/// The service files that the copy of step 3 puts beside the programs.
const ENGINE_PLIST: &str = "<plist>the engine</plist>\n";
const KEEPER_PLIST: &str = "<plist>the Keeper</plist>\n";
const ENGINE_UNIT: &str = "[Service]\nExecStart=the engine\n";
const KEEPER_UNIT: &str = "[Service]\nExecStart=the Keeper\n";

/// What `bastion doctor` prints when the new engine runs with its Keeper.
const DOCTOR_OK: &str = "ok   engine          the engine answers a ping; build e802-build
ok   keeper          the Keeper holds 0 descriptors
FAIL free-disk       9 bytes free on /tmp (10 needed)
";

/// The lines of an install that passes, after its `wait` lines.
const INSTALLED: [&str; 7] = [
    "step programs",
    "step services",
    "check ok engine",
    "check ok keeper",
    "check FAIL free-disk",
    "step started",
    "end ok",
];

/// `bastion chat list` with no turn running.
const IDLE_CHATS: &str = "c1  idle              0 wait   0 to approve  ws  a chat
c2  exited            0 wait   0 to approve  ws  another
";

/// `bastion chat list` with three turns running or starting.
const BUSY_CHATS: &str = "c1  running           0 wait   0 to approve  ws  a chat
c2  starting          0 wait   0 to approve  ws  another
c3  idle              0 wait   0 to approve  ws  a third
c4  running           1 wait   0 to approve  ws  a fourth
";

/// The probe line of the fake `tailscale`: its JSON on one line.
const TAILSCALE_LINE: &str = r#"tailscale {  "BackendState": "Running",  "Self": {"HostName": "build-box"}}"#;

/// What a run may take before the test kills it: far above a run whose
/// waits are fakes, so only a script that never ends meets it.
const RUN_LIMIT: Duration = Duration::from_secs(60);

/// The fake programs: one shell program under many names (its name is the
/// last part of `$0`). It appends `<name> <arguments>` to `$E802_CALLS`,
/// answers from the folder `$E802_CONTROL`, and never runs a real program.
/// One file for the whole test run: macOS scans each new program once, in
/// one queue, about 0.1 s each, and a set of fakes for each world made
/// this test take 100 s. `<root>/bin/bastion` and `bastiond` record as
/// `old-…` (an older install), a program under `$HOME` as `home-…`, and
/// `E802_AS=new-<name>` makes a staged program record as that (`new-bastiond
/// --build` prints `control/new-build`).
const FAKE: &str = r#"#!/bin/sh
control=$E802_CONTROL
if [ -n "${E802_AS:-}" ]; then
    record=$E802_AS
    name=${E802_AS#new-}
else
    name=${0##*/}
    case $0 in
    "$HOME"/*) record=home-$name ;;
    */bin/bastion | */bin/bastiond) record=old-$name ;;
    *) record=$name ;;
    esac
fi
printf '%s\n' "$record $*" >> "$E802_CALLS"
case $name in
uname)
    case "$1" in
    -s) /bin/cat "$control/uname-s" ;;
    -m) /bin/cat "$control/uname-m" ;;
    *) exit 64 ;;
    esac ;;
sudo)
    # It never runs its arguments.
    [ "$1" = -n ] || exit 64
    if [ -e "$control/sudo-ok" ]; then exit 0; fi
    echo 'sudo: a password is required' >&2
    exit 1 ;;
xcode-select)
    [ "$1" = -p ] || exit 64
    if [ -e "$control/no-xcode" ]; then echo 'xcode-select: error: no developer tools' >&2; exit 2; fi
    echo /Library/Developer/CommandLineTools ;;
codesign)
    if [ -e "$control/codesign-fails" ]; then exit 1; fi ;;
defaults)
    [ "$1" = read ] && [ "$2" = com.apple.finder ] || exit 64
    if [ -e "$control/defaults-$3" ]; then /bin/cat "$control/defaults-$3"; exit 0; fi
    echo "The domain/default pair of ($2, $3) does not exist" >&2
    exit 1 ;;
launchctl)
    # A job is loaded while jobs/<label> exists; stuck-<label> keeps it
    # answering after a bootout. A bootstrap needs its plist, and fails for
    # a job that is loaded, as launchd does.
    case "$1" in
    print)
        case "$2" in
        gui/*/*) [ -e "$control/jobs/${2##*/}" ] || [ -e "$control/stuck-${2##*/}" ] ;;
        gui/*) [ ! -e "$control/no-desktop" ] ;;
        *) exit 64 ;;
        esac ;;
    bootout)
        [ -e "$control/jobs/${2##*/}" ] || exit 3
        /bin/rm -f "$control/jobs/${2##*/}" ;;
    bootstrap)
        [ -f "$3" ] || exit 5
        label=${3##*/}
        label=${label%.plist}
        if [ -e "$control/jobs/$label" ]; then exit 5; fi
        : > "$control/jobs/$label" ;;
    *) exit 64 ;;
    esac ;;
systemctl)
    # A unit is active while units/<unit> exists. daemon-reload keeps the
    # unit files that it found in units-at-reload.
    [ "$1" = --user ] || exit 64
    case "$2" in
    show-environment) [ ! -e "$control/no-systemd" ] ;;
    daemon-reload) /bin/ls "$HOME/.config/systemd/user" > "$control/units-at-reload" 2>&1; exit 0 ;;
    is-active) [ "$3" = --quiet ] && [ -e "$control/units/$4" ] ;;
    start | restart) : > "$control/units/$3" ;;
    enable) ;;
    disable) [ "$3" = --now ] && /bin/rm -f "$control/units/$4" ;;
    *) exit 64 ;;
    esac ;;
loginctl)
    [ "$1" = show-user ] || exit 64
    if [ -e "$control/linger" ]; then /bin/cat "$control/linger"; else echo no; fi ;;
tailscale)
    [ "$1" = status ] || exit 64
    printf '{\n  "BackendState": "Running",\n  "Self": {"HostName": "build-box"}\n}\n' ;;
git | gh | claude | codex | opencode | curl)
    # Its version, and a second line that the probe drops.
    [ "$1" = --version ] || exit 64
    if [ -e "$control/$name-reads-stdin" ]; then /bin/cat > /dev/null; fi
    echo "$record version 9.9"
    echo 'a second line' ;;
sleep) ;;
bastiond)
    [ "$1" = --build ] || exit 64
    case $record in
    new-*) /bin/cat "$control/new-build" ;;
    *) echo e802-old ;;
    esac ;;
bastion)
    # chat list and doctor print <what>-<n> at their n-th call, else <what>.
    [ "$1" = --root ] && [ "$2" = "$E802_ROOT" ] || exit 64
    look() {
        n=$(/bin/cat "$control/$1-count" 2> /dev/null || echo 0)
        n=$((n + 1))
        echo "$n" > "$control/$1-count"
        /bin/cat "$control/$1-$n" 2> /dev/null || /bin/cat "$control/$1" 2> /dev/null
    }
    case "$3" in
    chat) [ "$4" = list ] || exit 64; look chats ;;
    doctor)
        if [ -e "$control/doctor-reads-stdin" ]; then /bin/cat > /dev/null; fi
        look doctor ;;
    token)
        [ "$4" = new ] || exit 64
        for arg in "$@"; do printf '%s\n' "$arg"; done > "$control/token-args"
        if [ -e "$control/token-fails" ]; then exit 1; fi
        echo 'device d-e802'
        echo 'token 0000000000000000000000000000000000000000000000000000000000000000' ;;
    *) exit 64 ;;
    esac ;;
*) exit 127 ;;
esac
"#;

/// The names under which the fake stands in every fakes folder.
const FAKES: [&str; 16] = [
    "uname",
    "sudo",
    "xcode-select",
    "codesign",
    "defaults",
    "launchctl",
    "systemctl",
    "loginctl",
    "tailscale",
    "sleep",
    "git",
    "gh",
    "claude",
    "codex",
    "opencode",
    "curl",
];

/// The real programs that the script runs, linked into each fakes folder:
/// they only read, or write under the temp folders of the test.
const REAL: [&str; 13] = [
    "id", "sed", "df", "awk", "dirname", "tr", "head", "grep", "mkdir", "chmod", "rm", "mv", "cp",
];

/// The folder of the shared programs, in the temp folder of cargo: the fake
/// `e802-fake`, and `e802-new-bastiond` and `e802-new-bastion`, the
/// programs that a copy stages (they run the fake as `new-<name>`). Each is
/// written again only when its text changed, so macOS scans it once.
fn shared() -> &'static Path {
    static FOLDER: OnceLock<PathBuf> = OnceLock::new();
    FOLDER.get_or_init(|| {
        let folder = Path::new(env!("CARGO_TARGET_TMPDIR")).to_path_buf();
        fs::create_dir_all(&folder).expect("the temp folder of cargo");
        let fake = folder.join("e802-fake");
        let staged = |name: &str| format!("#!/bin/sh\nE802_AS=new-{name} exec /bin/sh '{}' \"$@\"\n", World::text(&fake));
        for (name, text) in [
            ("e802-fake", FAKE.to_string()),
            ("e802-new-bastiond", staged("bastiond")),
            ("e802-new-bastion", staged("bastion")),
        ] {
            let path = folder.join(name);
            if fs::read_to_string(&path).ok().as_deref() != Some(text.as_str()) || mode_of(&path) != 0o755 {
                let next = folder.join(format!("{name}.{}", std::process::id()));
                fs::write(&next, text).expect("write a shared program");
                fs::set_permissions(&next, fs::Permissions::from_mode(0o755)).expect("make it executable");
                fs::rename(&next, &path).expect("put it in place");
            }
        }
        folder
    })
}

fn fake() -> PathBuf {
    shared().join("e802-fake")
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Os {
    Mac,
    Linux,
}

/// The shells that the script must run under.
fn shells() -> Vec<&'static str> {
    ["/bin/sh", "/bin/dash"]
        .into_iter()
        .filter(|shell| Path::new(shell).exists())
        .collect()
}

/// One machine: a temp folder with the fakes, `HOME`, the root (missing
/// until a test or the mode `root` makes it), the state of the fakes and
/// the record of their calls.
struct World {
    _temp: tempfile::TempDir,
    top: PathBuf,
    fakes: PathBuf,
    home: PathBuf,
    root: PathBuf,
    control: PathBuf,
    calls: PathBuf,
    uid: u32,
    user: String,
}

impl World {
    fn new(os: Os) -> World {
        let temp = tempfile::Builder::new()
            .prefix("pw")
            .tempdir_in("/tmp")
            .expect("a temp folder under /tmp");
        let top = temp.path().to_path_buf();
        let uid = fs::metadata(&top).expect("the temp folder").uid();
        let id = Command::new("/usr/bin/id").arg("-un").output().expect("id -un");
        let user = String::from_utf8_lossy(&id.stdout).trim().to_string();
        let world = World {
            fakes: top.join("fakes"),
            home: top.join("home"),
            root: top.join("root"),
            control: top.join("control"),
            calls: top.join("calls"),
            top,
            _temp: temp,
            uid,
            user,
        };
        for folder in [
            world.fakes.clone(),
            world.home.clone(),
            world.control.join("jobs"),
            world.control.join("units"),
        ] {
            fs::create_dir_all(folder).expect("a folder of the world");
        }
        let (system, machine) = match os {
            Os::Mac => ("Darwin", "arm64"),
            Os::Linux => ("Linux", "aarch64"),
        };
        world.uname(system, machine);
        for name in FAKES {
            world.link(&world.fakes.join(name));
        }
        for name in REAL {
            let real = ["/bin", "/usr/bin"]
                .iter()
                .map(|folder| Path::new(folder).join(name))
                .find(|path| path.exists())
                .unwrap_or_else(|| panic!("{name} is not in /bin or /usr/bin"));
            std::os::unix::fs::symlink(real, world.fakes.join(name)).expect("a link to a real program");
        }
        world
    }

    /// What the fake `uname` answers to `-s` and `-m`.
    fn uname(&self, system: &str, machine: &str) {
        self.set("uname-s", &format!("{system}\n"));
        self.set("uname-m", &format!("{machine}\n"));
    }

    fn text(path: &Path) -> String {
        path.to_str().expect("a path in UTF-8").to_string()
    }

    fn root_text(&self) -> String {
        World::text(&self.root)
    }

    fn bin(&self) -> PathBuf {
        self.root.join("bin")
    }

    fn staged(&self) -> PathBuf {
        self.root.join("state/tmp/install")
    }

    /// The fake under the name of the last part of `path`.
    fn link(&self, path: &Path) {
        std::os::unix::fs::symlink(fake(), path).expect("a link to the fake");
    }

    /// The staged program `name`: a hard link to the shared one (a copy
    /// when the two folders are on two volumes). The script renames it.
    fn stage_program(&self, name: &str) {
        let shared = shared().join(format!("e802-new-{name}"));
        let path = self.staged().join(name);
        if fs::hard_link(&shared, &path).is_err() {
            fs::copy(&shared, &path).expect("a staged program");
        }
    }

    /// The staged program `name` as a file of its own with mode 0600, as a
    /// copy may leave it: the script makes it 0755. (A new file costs a
    /// scan of macOS; only the test of the mode needs one.)
    fn stage_own_program(&self, name: &str) {
        let path = self.staged().join(name);
        fs::remove_file(&path).expect("remove the staged link");
        fs::copy(shared().join(format!("e802-new-{name}")), &path).expect("a staged program");
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).expect("mode 0600");
    }

    /// A file of `control`, read by the fakes.
    fn set(&self, name: &str, text: &str) {
        fs::write(self.control.join(name), text).expect("write a control file");
    }

    fn flag(&self, name: &str) {
        self.set(name, "");
    }

    /// A launchd job that is loaded.
    fn job(&self, label: &str) {
        self.set(&format!("jobs/{label}"), "");
    }

    fn jobs(&self) -> Vec<String> {
        names_in(&self.control.join("jobs"))
    }

    /// A systemd unit that is active.
    fn unit(&self, unit: &str) {
        self.set(&format!("units/{unit}"), "");
    }

    fn units(&self) -> Vec<String> {
        names_in(&self.control.join("units"))
    }

    fn calls(&self) -> Vec<String> {
        fs::read_to_string(&self.calls)
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// The calls of these programs, in their order.
    fn calls_of(&self, programs: &[&str]) -> Vec<String> {
        self.calls()
            .into_iter()
            .filter(|call| programs.contains(&call.split(' ').next().unwrap_or_default()))
            .collect()
    }

    /// The calls that are not `uname`, which every run makes first.
    fn calls_after_uname(&self) -> Vec<String> {
        self.calls().into_iter().filter(|call| !call.starts_with("uname ")).collect()
    }

    fn count(&self, call: &str) -> usize {
        self.calls().iter().filter(|line| *line == call).count()
    }

    fn clear_calls(&self) {
        fs::write(&self.calls, "").expect("clear the calls");
    }

    /// An install that is there already: its programs in `<root>/bin/`.
    fn old_install(&self) {
        fs::create_dir_all(self.bin()).expect("the folder bin");
        self.link(&self.bin().join("bastiond"));
        self.link(&self.bin().join("bastion"));
    }

    /// What the copy of step 3 puts into `<root>/state/tmp/install/`: the
    /// new programs, whose `bastiond --build` prints `build`, and the
    /// service files of `os`.
    fn stage(&self, os: Os, build: &str) {
        let staged = self.staged();
        self.stage_program("bastiond");
        self.stage_program("bastion");
        self.set("new-build", &format!("{build}\n"));
        let files = match os {
            Os::Mac => [("engine.plist", ENGINE_PLIST), ("keeper.plist", KEEPER_PLIST)],
            Os::Linux => [("engine.service", ENGINE_UNIT), ("keeper.service", KEEPER_UNIT)],
        };
        for (name, text) in files {
            fs::write(staged.join(name), text).expect("a staged service file");
        }
    }

    /// The 15 lines of 4.2, each value in single quotes, `'` as `'\''`.
    /// The defaults are those of a test install under `/tmp` with the
    /// suffix `e802`, with small tries.
    fn assignments(&self, mode: &str, values: &[(&str, &str)]) -> String {
        for (name, _) in values {
            assert!(NAMES.contains(name), "{name} is not a name of 4.2");
        }
        let root = self.root_text();
        let fakes = World::text(&self.fakes);
        let defaults = [
            mode,
            root.as_str(),
            "48100",
            "e802",
            "1",
            "1",
            fakes.as_str(),
            BUILD,
            "0",
            "",
            "3",
            "5",
            "3",
            "3",
            "2",
        ];
        NAMES
            .iter()
            .zip(defaults)
            .map(|(name, default)| {
                let value = values.iter().find(|(given, _)| given == name).map_or(default, |(_, value)| *value);
                format!("{name}='{}'\n", value.replace('\'', r"'\''"))
            })
            .collect()
    }

    /// Runs the script in `mode` with `shell -s`.
    fn run(&self, shell: &'static str, mode: &str, values: &[(&str, &str)]) -> Run {
        let input = format!("{}{SCRIPT}", self.assignments(mode, values));
        // Every fake that is there is the fake, never a real program.
        let fake = fs::canonicalize(fake()).expect("the fake");
        for name in FAKES {
            let path = self.fakes.join(name);
            if fs::symlink_metadata(&path).is_ok() {
                assert_eq!(fs::canonicalize(&path).ok(), Some(fake.clone()), "{name} is not the fake");
            }
        }
        let mut child = Command::new(shell)
            .arg("-s")
            .env_clear()
            .env("HOME", &self.home)
            .env("PATH", &self.fakes)
            .env("E802_CALLS", &self.calls)
            .env("E802_CONTROL", &self.control)
            .env("E802_ROOT", &self.root)
            .current_dir(&self.home)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("the shell starts");
        let mut stdin = child.stdin.take().expect("the standard input of the shell");
        let writer = std::thread::spawn(move || stdin.write_all(input.as_bytes()));
        let pid = child.id();
        let (send, receive) = mpsc::channel();
        std::thread::spawn(move || {
            // The receiver is gone only when the test already failed on the limit.
            send.send(child.wait_with_output()).ok();
        });
        let output = match receive.recv_timeout(RUN_LIMIT) {
            Ok(Ok(output)) => output,
            Ok(Err(error)) => panic!("{shell} -s could not be read: {error}"),
            Err(_) => {
                let kill = Command::new("/bin/kill").args(["-KILL", &pid.to_string()]).status();
                panic!("{shell} -s did not end in {RUN_LIMIT:?} (kill: {kill:?})");
            }
        };
        let note = match writer.join() {
            Ok(Ok(())) => String::new(),
            Ok(Err(error)) => format!(" (the shell ended before it read its whole input: {error})"),
            Err(_) => " (the writer of the input panicked)".to_string(),
        };
        Run {
            shell,
            mode: mode.to_string(),
            status: output.status.code(),
            lines: String::from_utf8_lossy(&output.stdout).lines().map(str::to_string).collect(),
            stderr: String::from_utf8_lossy(&output.stderr).to_string(),
            note,
        }
    }

    /// Step 2 of 5.1: the script in the mode `root`.
    fn make_root(&self, shell: &'static str, values: &[(&str, &str)]) {
        let run = self.run(shell, "root", values);
        assert_eq!(run.lines, ["step root", "end ok"], "{}", run.show());
    }
}

/// A Mac or a Linux machine that is ready for the mode `install`: the root
/// made by the script, an older install, the new files staged, a `doctor`
/// that passes, no turn running, and no call recorded yet.
fn ready(os: Os, shell: &'static str, values: &[(&str, &str)]) -> World {
    let world = World::new(os);
    world.make_root(shell, values);
    world.old_install();
    world.stage(os, BUILD);
    world.set("doctor", DOCTOR_OK);
    world.set("chats", IDLE_CHATS);
    world.clear_calls();
    world
}

/// What one run of the script printed.
struct Run {
    shell: &'static str,
    mode: String,
    status: Option<i32>,
    lines: Vec<String>,
    stderr: String,
    note: String,
}

impl Run {
    fn show(&self) -> String {
        format!(
            "{} -s in the mode {:?} ended with {:?}{}\nit printed:\n{}\nstandard error:\n{}",
            self.shell,
            self.mode,
            self.status,
            self.note,
            self.lines.join("\n"),
            self.stderr
        )
    }

    fn ok(&self) -> bool {
        self.status == Some(0)
    }

    fn last(&self) -> &str {
        self.lines.last().map_or("", String::as_str)
    }

    /// The text of the first line whose word is `word`.
    fn value(&self, word: &str) -> Option<&str> {
        self.lines.iter().find_map(|line| match line.split_once(' ') {
            Some((first, text)) if first == word => Some(text),
            _ => None,
        })
    }

    /// The lines that are not `wait <n>`.
    fn without_waits(&self) -> Vec<&str> {
        self.lines
            .iter()
            .map(String::as_str)
            .filter(|line| !line.starts_with("wait "))
            .collect()
    }
}

/// Every entry under `dir` and `dir` itself, as `<path> <mode> <size>
/// <modified>`, sorted: two listings differ when a file appears, goes or
/// changes. With `folder_times` false a folder shows its path and mode only.
fn listing(dir: &Path, folder_times: bool) -> Vec<String> {
    fn walk(base: &Path, path: &Path, folder_times: bool, out: &mut Vec<String>) {
        let meta = fs::symlink_metadata(path).expect("the metadata of an entry");
        let name = path.strip_prefix(base).expect("an entry under the base").display().to_string();
        if meta.is_dir() && !folder_times {
            out.push(format!("{name}/ {:o}", meta.mode()));
        } else {
            out.push(format!(
                "{name} {:o} {} {}.{}",
                meta.mode(),
                meta.size(),
                meta.mtime(),
                meta.mtime_nsec()
            ));
        }
        if meta.is_dir() {
            for entry in fs::read_dir(path).expect("read a folder") {
                walk(base, &entry.expect("an entry").path(), folder_times, out);
            }
        }
    }
    let mut out = Vec::new();
    if dir.exists() {
        walk(dir, dir, folder_times, &mut out);
    }
    out.sort();
    out
}

fn names_in(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir)
        .expect("read a folder")
        .map(|entry| entry.expect("an entry").file_name().to_string_lossy().to_string())
        .collect();
    names.sort();
    names
}

/// The position of the first call that starts with `start`.
fn position(calls: &[String], start: &str) -> usize {
    calls
        .iter()
        .position(|call| call.starts_with(start))
        .unwrap_or_else(|| panic!("no call starts with {start:?}:\n{}", calls.join("\n")))
}

fn read(path: &Path) -> String {
    fs::read_to_string(path).unwrap_or_else(|error| format!("<{}: {error}>", path.display()))
}

fn mode_of(path: &Path) -> u32 {
    fs::metadata(path).map(|meta| meta.mode() & 0o7777).unwrap_or(0)
}

/// A line `<word> <text>`, the word in `[a-z_]`.
fn is_word_line(line: &str) -> bool {
    line.split_once(' ')
        .is_some_and(|(word, _)| !word.is_empty() && word.chars().all(|c| c.is_ascii_lowercase() || c == '_'))
}

/// The lines of a probe with the free space as `disk_kib <n>`.
fn with_disk_as_n(run: &Run) -> Vec<String> {
    run.lines
        .iter()
        .map(|line| match line.strip_prefix("disk_kib ") {
            Some(kib) if !kib.is_empty() && kib.bytes().all(|b| b.is_ascii_digit()) => "disk_kib <n>".to_string(),
            _ => line.clone(),
        })
        .collect()
}

#[test]
fn e802_probe_changes_nothing() {
    for shell in shells() {
        for os in [Os::Mac, Os::Linux] {
            let world = World::new(os);
            world.old_install();
            // A claude in the home folder, first in PW_PATH through `@HOME@`.
            let local = world.home.join(".local/bin");
            fs::create_dir_all(&local).expect("~/.local/bin");
            world.link(&local.join("claude"));
            world.set("defaults-FXICloudDriveDocuments", "1\n");
            if os == Os::Linux {
                world.flag("sudo-ok");
            }
            let path = format!("@HOME@/.local/bin:{}", World::text(&world.fakes));
            let folders = [world.root.clone(), world.home.clone(), world.fakes.clone()];
            let before: Vec<Vec<String>> = folders.iter().map(|folder| listing(folder, true)).collect();

            let run = world.run(shell, "probe", &[("PW_PATH", &path)]);

            let after: Vec<Vec<String>> = folders.iter().map(|folder| listing(folder, true)).collect();
            assert_eq!(
                before,
                after,
                "the probe changed a file under the root, HOME or the fakes: {}",
                run.show()
            );
            assert!(run.ok(), "{}", run.show());
            for line in &run.lines {
                assert!(is_word_line(line), "{line:?} is not `<word> <text>`: {}", run.show());
            }
            let tool_of = |name: &str| format!("tool {name} {name} version 9.9");
            let mut expected = vec![
                format!("os {}", if os == Os::Mac { "macos" } else { "linux" }),
                "arch arm64".to_string(),
                format!("user {}", world.user),
                format!("home {}", World::text(&world.home)),
                "disk_kib <n>".to_string(),
                "root mine".to_string(),
                format!("sudo {}", if os == Os::Mac { "no" } else { "yes" }),
                TAILSCALE_LINE.to_string(),
                tool_of("git"),
                tool_of("gh"),
                "tool claude home-claude version 9.9".to_string(),
                tool_of("codex"),
                tool_of("opencode"),
                tool_of("curl"),
            ];
            let mut calls: Vec<String> = [
                "uname -s",
                "uname -m",
                "sudo -n true",
                "tailscale status --json --peers=false",
                "git --version",
                "gh --version",
                "home-claude --version",
                "codex --version",
                "opencode --version",
                "curl --version",
            ]
            .map(str::to_string)
            .to_vec();
            match os {
                Os::Mac => {
                    expected.extend(["desktop yes".to_string(), "icloud 0 1".to_string()]);
                    calls.extend([
                        format!("launchctl print gui/{}", world.uid),
                        "defaults read com.apple.finder FXICloudDriveDesktop".to_string(),
                        "defaults read com.apple.finder FXICloudDriveDocuments".to_string(),
                    ]);
                }
                Os::Linux => {
                    expected.extend(["systemd yes".to_string(), "linger no".to_string()]);
                    calls.extend([
                        "systemctl --user show-environment".to_string(),
                        format!("loginctl show-user {} -p Linger --value", world.user),
                    ]);
                }
            }
            expected.extend([format!("engine {OLD_BUILD}"), "end ok".to_string()]);
            calls.push("old-bastiond --build".to_string());
            assert_eq!(with_disk_as_n(&run), expected, "the words of probe, in their order: {}", run.show());
            assert_eq!(world.calls(), calls, "the probe only looks: {}", run.show());
        }
    }
}

#[test]
fn e802_probe_missing_writable() {
    for shell in shells() {
        let world = World::new(Os::Mac);
        let open = world.top.join("open");
        let locked = world.top.join("locked");
        fs::create_dir_all(&open).expect("a folder that can be written");
        fs::create_dir_all(&locked).expect("a folder");
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o555)).expect("a folder that cannot be written");
        for (root, expected) in [(open.join("root"), "missing writable"), (locked.join("root"), "missing")] {
            let run = world.run(shell, "probe", &[("PW_ROOT", &World::text(&root))]);
            assert!(run.ok() && run.last() == "end ok", "{}", run.show());
            assert_eq!(run.value("root"), Some(expected), "{}", run.show());
            assert!(
                run.value("disk_kib").is_some_and(|kib| kib.parse::<u64>().is_ok()),
                "{}",
                run.show()
            );
            assert_eq!(run.value("engine"), Some("none"), "{}", run.show());
            assert!(!root.exists(), "the probe made the root: {}", run.show());
        }
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o755)).expect("writable again");
    }
}

#[test]
fn e802_probe_root_other() {
    for shell in shells() {
        let world = World::new(Os::Mac);
        // A root that is there and is not a folder of this user.
        let root = world.top.join("a-file");
        fs::write(&root, "not a folder").expect("a file");
        let run = world.run(shell, "probe", &[("PW_ROOT", &World::text(&root))]);
        assert!(run.ok() && run.last() == "end ok", "{}", run.show());
        assert_eq!(run.value("root"), Some("other"), "{}", run.show());
        assert_eq!(read(&root), "not a folder", "{}", run.show());
    }
}

/// A root under `/tmp` can hold a program of another user. The probe runs
/// `bin/bastiond --build` only when that program belongs to this user:
/// here it resolves to a program of the system, which must not run.
#[test]
fn e802_probe_runs_no_program_of_another_user() {
    let other = Path::new("/usr/bin/true");
    for shell in shells() {
        let world = World::new(Os::Mac);
        let owner = fs::metadata(other).expect("/usr/bin/true is there").uid();
        assert_ne!(owner, world.uid, "this test needs a program of another user");
        fs::create_dir_all(world.bin()).expect("the folder bin");
        std::os::unix::fs::symlink(other, world.bin().join("bastiond")).expect("a link");
        let run = world.run(shell, "probe", &[]);
        assert!(run.ok() && run.last() == "end ok", "{}", run.show());
        assert_eq!(run.value("root"), Some("mine"), "{}", run.show());
        assert_eq!(run.value("engine"), Some("none"), "a program of another user ran: {}", run.show());
    }
}

/// A root that is a link (another user can plant one under `/tmp`, and
/// change it later) is `root other`: the probe runs nothing in it, and the
/// modes `root`, `install`, `token` and `remove` refuse it. Nothing is
/// written in the folder that the link names.
#[test]
fn e802_root_link_refused() {
    let looks = [
        "uname ",
        "sudo -n true",
        "tailscale status",
        "launchctl print gui/",
        "defaults read ",
        "systemctl --user show-environment",
        "loginctl show-user ",
    ];
    for shell in shells() {
        for os in [Os::Mac, Os::Linux] {
            let world = ready(os, shell, &[]);
            world.set("linger", "yes\n");
            let target = world.top.join("target");
            fs::rename(&world.root, &target).expect("move the root");
            std::os::unix::fs::symlink(&target, &world.root).expect("a root that is a link");
            let before = listing(&target, true);

            let run = world.run(shell, "probe", &[]);
            assert!(run.ok() && run.last() == "end ok", "{}", run.show());
            assert_eq!(run.value("root"), Some("other"), "{}", run.show());
            assert_eq!(run.value("engine"), Some("none"), "{}", run.show());
            for mode in ["root", "install", "token", "remove"] {
                let run = world.run(shell, mode, &[]);
                assert_eq!(run.lines, ["fail root_owner"], "{}", run.show());
                assert_eq!(run.status, Some(1), "{}", run.show());
                assert_eq!(listing(&target, true), before, "a file changed behind the link: {}", run.show());
            }
            let changes: Vec<String> = world
                .calls()
                .into_iter()
                .filter(|call| !call.ends_with(" --version") && !looks.iter().any(|look| call.starts_with(look)))
                .collect();
            assert!(changes.is_empty(), "{os:?} under {shell}: more than looks:\n{}", changes.join("\n"));
            assert!(!world.home.join("Library").exists() && !world.home.join(".config").exists());
        }
    }
}

#[test]
fn e802_probe_os_and_arch() {
    let cases = [
        ("Darwin", "arm64", "macos", "arm64"),
        ("Darwin", "x86_64", "macos", "x86_64"),
        ("Linux", "aarch64", "linux", "arm64"),
        ("Linux", "x86_64", "linux", "x86_64"),
        ("Linux", "amd64", "linux", "x86_64"),
        ("FreeBSD", "riscv64", "other", "other"),
    ];
    for shell in shells() {
        let world = World::new(Os::Mac);
        for (system, machine, os, arch) in cases {
            world.uname(system, machine);
            let run = world.run(shell, "probe", &[]);
            assert!(run.ok() && run.last() == "end ok", "{}", run.show());
            let first: Vec<&str> = run.lines.iter().take(2).map(String::as_str).collect();
            assert_eq!(first, [format!("os {os}"), format!("arch {arch}")], "{}", run.show());
            assert_eq!(run.value("desktop").is_some(), os == "macos", "{}", run.show());
            assert_eq!(run.value("systemd").is_some(), os == "linux", "{}", run.show());
        }
    }
}

#[test]
fn e802_git_shim_not_run() {
    assert!(Path::new("/usr/bin/git").exists(), "this test needs a git at /usr/bin/git");
    for shell in shells() {
        let world = World::new(Os::Mac);
        // No git among the fakes: the one found is /usr/bin/git.
        fs::remove_file(world.fakes.join("git")).expect("no fake git");
        world.flag("no-xcode");
        let path = format!("{}:/usr/bin", World::text(&world.fakes));
        let run = world.run(shell, "probe", &[("PW_PATH", &path)]);
        assert!(run.ok() && run.last() == "end ok", "{}", run.show());
        assert_eq!(run.value("tool"), Some("git -"), "the shim of /usr/bin/git ran: {}", run.show());
        assert!(run.lines.contains(&"tool gh gh version 9.9".to_string()), "{}", run.show());
        assert_eq!(world.calls_of(&["xcode-select"]), ["xcode-select -p"], "{}", run.show());
    }
}

#[test]
fn e802_root_without_sudo_fails_with_word() {
    for shell in shells() {
        let world = World::new(Os::Mac);
        let locked = world.top.join("locked");
        fs::create_dir_all(&locked).expect("a folder");
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o555)).expect("a folder that cannot be written");
        let root = World::text(&locked.join("root"));
        let run = world.run(shell, "root", &[("PW_ROOT", &root)]);
        assert_eq!(run.last(), "fail root_sudo", "{}", run.show());
        assert_ne!(run.status, Some(0), "{}", run.show());
        assert_eq!(world.calls_of(&["sudo"]), [format!("sudo -n mkdir -p {root}")], "{}", run.show());
        assert!(!locked.join("root").exists(), "{}", run.show());
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o755)).expect("writable again");
    }
}

#[test]
fn e802_root_owner_and_folders_words() {
    for shell in shells() {
        // sudo says yes but the root is still not a folder of the user.
        let world = World::new(Os::Mac);
        let locked = world.top.join("locked");
        fs::create_dir_all(&locked).expect("a folder");
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o555)).expect("a folder that cannot be written");
        world.flag("sudo-ok");
        let root = World::text(&locked.join("root"));
        let run = world.run(shell, "root", &[("PW_ROOT", &root)]);
        assert_eq!(run.lines, ["fail root_owner"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
        assert_eq!(
            world.calls_of(&["sudo"]),
            [format!("sudo -n mkdir -p {root}"), format!("sudo -n chown {} {root}", world.user)],
            "{}",
            run.show()
        );
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o755)).expect("writable again");

        // The root is the user's, but `state` cannot be a folder.
        let world = World::new(Os::Mac);
        fs::create_dir_all(&world.root).expect("the root");
        fs::write(world.root.join("state"), "a file").expect("a file named state");
        let run = world.run(shell, "root", &[]);
        assert_eq!(run.lines, ["fail folders"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
        assert!(world.calls_of(&["sudo"]).is_empty(), "{}", run.show());
    }
}

#[test]
fn e802_test_root_settings() {
    for shell in shells() {
        let world = World::new(Os::Mac);
        let state = world.root.join("state");
        let settings = state.join("settings.json");
        let run = world.run(shell, "root", &[]);
        assert_eq!(run.lines, ["step root", "end ok"], "{}", run.show());
        assert!(
            world.root.is_dir() && world.bin().is_dir() && world.root.join("projects").is_dir(),
            "{}",
            run.show()
        );
        assert_eq!(mode_of(&state), 0o700, "{}", run.show());
        let root = world.root_text();
        assert_eq!(
            read(&settings),
            format!("{{\"projects_folder\": \"{root}/projects\"}}\n"),
            "{}",
            run.show()
        );
        let json: serde_json::Value = serde_json::from_str(&read(&settings)).expect("settings.json is JSON");
        assert_eq!(
            json,
            serde_json::json!({ "projects_folder": format!("{root}/projects") }),
            "{}",
            run.show()
        );
        assert!(names_in(&world.staged()).is_empty(), "{}", run.show());
        assert!(
            world.calls_of(&["sudo"]).is_empty(),
            "no sudo for a root whose parent can be written: {}",
            run.show()
        );

        // Again: a file that is there stays, the mode comes back, the staging folder is emptied.
        let own = "{\"projects_folder\": \"/elsewhere\"}\n";
        fs::write(&settings, own).expect("settings of the owner");
        fs::set_permissions(&state, fs::Permissions::from_mode(0o755)).expect("mode 0755");
        fs::write(world.staged().join("bastiond"), "an old copy").expect("a staged file");
        let run = world.run(shell, "root", &[]);
        assert_eq!(run.lines, ["step root", "end ok"], "{}", run.show());
        assert_eq!(read(&settings), own, "settings.json was written over: {}", run.show());
        assert_eq!(mode_of(&state), 0o700, "{}", run.show());
        assert!(names_in(&world.staged()).is_empty(), "{}", run.show());

        // Without the test options: no settings.json and no projects folder.
        let world = World::new(Os::Mac);
        let run = world.run(shell, "root", &[("PW_TEST", "0"), ("PW_SUFFIX", ""), ("PW_IN_ROOT", "0")]);
        assert_eq!(run.lines, ["step root", "end ok"], "{}", run.show());
        assert!(!world.root.join("state/settings.json").exists(), "{}", run.show());
        assert!(!world.root.join("projects").exists(), "{}", run.show());
        assert_eq!(mode_of(&world.root.join("state")), 0o700, "{}", run.show());
    }
}

#[test]
fn e802_install_macos_test_root() {
    for shell in shells() {
        for keeper_runs in [false, true] {
            let world = ready(Os::Mac, shell, &[]);
            world.stage_own_program("bastiond");
            world.stage_own_program("bastion");
            world.job(ENGINE);
            if keeper_runs {
                world.job(KEEPER);
            }
            let staged = world.staged();
            let inode = fs::metadata(staged.join("bastiond")).expect("staged bastiond").ino();
            let new_bastion = read(&staged.join("bastion"));

            let run = world.run(shell, "install", &[]);

            assert_eq!(run.lines, INSTALLED, "{}", run.show());
            assert!(run.ok(), "{}", run.show());
            for name in ["bastiond", "bastion"] {
                assert_eq!(mode_of(&world.bin().join(name)), 0o755, "{name}: {}", run.show());
                assert!(!staged.join(name).exists(), "{name} stayed in the staging folder: {}", run.show());
            }
            let renamed = fs::metadata(world.bin().join("bastiond")).expect("bin/bastiond").ino();
            assert_eq!(renamed, inode, "bastiond was not renamed into bin/: {}", run.show());
            assert_eq!(read(&world.bin().join("bastion")), new_bastion, "{}", run.show());

            let services = world.root.join("state/services");
            assert_eq!(read(&services.join(format!("{ENGINE}.plist"))), ENGINE_PLIST, "{}", run.show());
            assert_eq!(read(&services.join(format!("{KEEPER}.plist"))), KEEPER_PLIST, "{}", run.show());
            assert!(!world.home.join("Library").exists(), "a plist went to ~/Library: {}", run.show());

            let staged_text = World::text(&staged);
            assert_eq!(
                world.calls_of(&["codesign"]),
                [
                    format!("codesign --force --sign - {staged_text}/bastiond"),
                    format!("codesign --force --sign - {staged_text}/bastion"),
                ],
                "{}",
                run.show()
            );
            let uid = world.uid;
            let services_text = World::text(&services);
            let mut changes = vec![format!("launchctl bootout gui/{uid}/{ENGINE}")];
            if !keeper_runs {
                changes.push(format!("launchctl bootstrap gui/{uid} {services_text}/{KEEPER}.plist"));
            }
            changes.push(format!("launchctl bootstrap gui/{uid} {services_text}/{ENGINE}.plist"));
            let launchctl: Vec<String> = world
                .calls_of(&["launchctl"])
                .into_iter()
                .filter(|call| !call.starts_with("launchctl print"))
                .collect();
            assert_eq!(launchctl, changes, "{}", run.show());
            assert_eq!(world.jobs(), [ENGINE, KEEPER], "{}", run.show());

            let calls = world.calls();
            let root = world.root_text();
            let order = [
                position(&calls, "codesign "),
                position(&calls, "new-bastiond --build"),
                position(&calls, &format!("old-bastion --root {root} chat list")),
                position(&calls, "launchctl bootout"),
                position(&calls, &format!("new-bastion --root {root} doctor")),
            ];
            assert!(
                order.windows(2).all(|pair| pair[0] < pair[1]),
                "the order of the steps:\n{}",
                calls.join("\n")
            );
            assert!(world.calls_of(&["sudo", "systemctl", "loginctl"]).is_empty(), "{}", run.show());
        }
    }
}

/// A root that is not under `/tmp` (`deploy-host.sh --test`, 5.4): the
/// plists go to `~/Library/LaunchAgents/`, here in the temp `HOME`, with
/// the test labels.
#[test]
fn e802_install_macos_launch_agents() {
    for shell in shells() {
        let world = ready(Os::Mac, shell, &[]);
        let run = world.run(shell, "install", &[("PW_IN_ROOT", "0")]);
        assert_eq!(run.lines, INSTALLED, "{}", run.show());
        let agents = world.home.join("Library/LaunchAgents");
        assert_eq!(read(&agents.join(format!("{ENGINE}.plist"))), ENGINE_PLIST, "{}", run.show());
        assert_eq!(read(&agents.join(format!("{KEEPER}.plist"))), KEEPER_PLIST, "{}", run.show());
        assert!(!world.root.join("state/services").exists(), "{}", run.show());
        let agents = World::text(&agents);
        let uid = world.uid;
        let launchctl: Vec<String> = world
            .calls_of(&["launchctl"])
            .into_iter()
            .filter(|call| !call.starts_with("launchctl print"))
            .collect();
        assert_eq!(
            launchctl,
            [
                format!("launchctl bootout gui/{uid}/{ENGINE}"),
                format!("launchctl bootstrap gui/{uid} {agents}/{KEEPER}.plist"),
                format!("launchctl bootstrap gui/{uid} {agents}/{ENGINE}.plist"),
            ],
            "{}",
            run.show()
        );
    }
}

#[test]
fn e802_install_linux_units() {
    for shell in shells() {
        // A test install: linger off (sudo turns it on), the Keeper not active.
        let world = ready(Os::Linux, shell, &[]);
        world.flag("sudo-ok");
        world.unit(UNIT_ENGINE);
        let run = world.run(shell, "install", &[]);
        assert_eq!(run.lines, INSTALLED, "{}", run.show());
        let units = world.home.join(".config/systemd/user");
        assert_eq!(read(&units.join(UNIT_ENGINE)), ENGINE_UNIT, "{}", run.show());
        assert_eq!(read(&units.join(UNIT_KEEPER)), KEEPER_UNIT, "{}", run.show());
        assert_eq!(
            read(&world.control.join("units-at-reload")),
            format!("{UNIT_ENGINE}\n{UNIT_KEEPER}\n"),
            "{}",
            run.show()
        );
        let user = &world.user;
        assert_eq!(
            world.calls_of(&["sudo", "loginctl", "systemctl", "launchctl", "codesign"]),
            [
                format!("loginctl show-user {user} -p Linger --value"),
                format!("sudo -n loginctl enable-linger {user}"),
                "systemctl --user daemon-reload".to_string(),
                format!("systemctl --user is-active --quiet {UNIT_KEEPER}"),
                format!("systemctl --user start {UNIT_KEEPER}"),
                format!("systemctl --user restart {UNIT_ENGINE}"),
            ],
            "a test install is started, never enabled: {}",
            run.show()
        );
        assert_eq!(world.units(), [UNIT_ENGINE, UNIT_KEEPER], "{}", run.show());
        assert_eq!(mode_of(&world.bin().join("bastiond")), 0o755, "{}", run.show());
        assert!(!world.root.join("state/services").exists(), "{}", run.show());

        // A stable install: linger on, the Keeper active.
        let stable = [("PW_SUFFIX", ""), ("PW_TEST", "0"), ("PW_IN_ROOT", "0")];
        let world = ready(Os::Linux, shell, &stable);
        world.set("linger", "yes\n");
        world.unit("bastion-keeper.service");
        let run = world.run(shell, "install", &stable);
        assert_eq!(run.lines, INSTALLED, "{}", run.show());
        let units = world.home.join(".config/systemd/user");
        assert_eq!(read(&units.join("bastion-engine.service")), ENGINE_UNIT, "{}", run.show());
        assert_eq!(read(&units.join("bastion-keeper.service")), KEEPER_UNIT, "{}", run.show());
        assert_eq!(
            world.calls_of(&["sudo", "loginctl", "systemctl", "launchctl", "codesign"]),
            [
                format!("loginctl show-user {user} -p Linger --value", user = world.user),
                "systemctl --user daemon-reload".to_string(),
                "systemctl --user is-active --quiet bastion-keeper.service".to_string(),
                "systemctl --user restart bastion-engine.service".to_string(),
                "systemctl --user enable bastion-keeper.service bastion-engine.service".to_string(),
            ],
            "{}",
            run.show()
        );
    }
}

#[test]
fn e802_linger_fails_with_word() {
    for shell in shells() {
        let world = ready(Os::Linux, shell, &[]);
        let run = world.run(shell, "install", &[]);
        assert_eq!(run.lines, ["step programs", "fail linger"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
        assert!(!world.home.join(".config").exists(), "{}", run.show());
        assert!(world.calls_of(&["systemctl"]).is_empty(), "{}", run.show());
    }
}

#[test]
fn e802_service_json() {
    for shell in shells() {
        for (os, engine, keeper) in [(Os::Mac, ENGINE, KEEPER), (Os::Linux, UNIT_ENGINE, UNIT_KEEPER)] {
            let world = ready(os, shell, &[]);
            world.set("linger", "yes\n");
            let run = world.run(shell, "install", &[]);
            assert_eq!(run.lines, INSTALLED, "{}", run.show());
            let text = read(&world.root.join("state/service.json"));
            assert_eq!(
                text,
                format!("{{\"engine\": \"{engine}\", \"keeper\": \"{keeper}\"}}\n"),
                "{}",
                run.show()
            );
            let json: serde_json::Value = serde_json::from_str(&text).expect("service.json is JSON");
            assert_eq!(json, serde_json::json!({ "engine": engine, "keeper": keeper }), "{}", run.show());
            // As `doctor` reads it (card E810): a label of 5.3 is `[A-Za-z0-9.-]`.
            for name in [engine, keeper] {
                let label = name.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-');
                assert!(label, "{name}: {}", run.show());
            }
        }
    }
}

#[test]
fn e802_build_mismatch_fails() {
    for shell in shells() {
        for (build, what) in [("other-build", "another build"), ("", "no build")] {
            let world = ready(Os::Mac, shell, &[]);
            world.set("new-build", build);
            let bin = listing(&world.bin(), true);
            let run = world.run(shell, "install", &[]);
            assert_eq!(run.lines, ["fail build"], "{what}: {}", run.show());
            assert_eq!(run.status, Some(1), "{what}: {}", run.show());
            assert_eq!(listing(&world.bin(), true), bin, "{what}: bin/ changed: {}", run.show());
            assert!(world.staged().join("bastion").exists(), "{what}: {}", run.show());
            assert!(world.calls_of(&["launchctl", "old-bastion"]).is_empty(), "{what}: {}", run.show());
            assert!(!world.root.join("state/service.json").exists(), "{what}: {}", run.show());
        }
    }
}

#[test]
fn e802_codesign_and_program_words() {
    for shell in shells() {
        let world = ready(Os::Mac, shell, &[]);
        world.flag("codesign-fails");
        let bin = listing(&world.bin(), true);
        let run = world.run(shell, "install", &[]);
        assert_eq!(run.lines, ["fail codesign"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
        assert_eq!(listing(&world.bin(), true), bin, "{}", run.show());

        // Nothing staged: the copy did not happen.
        let world = ready(Os::Mac, shell, &[]);
        fs::remove_file(world.staged().join("bastion")).expect("remove a staged program");
        let run = world.run(shell, "install", &[]);
        assert_eq!(run.lines, ["fail program"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
    }
}

#[test]
fn e802_turn_wait() {
    for shell in shells() {
        // Turns that keep running: a `wait` each PW_TURN_STEP seconds, then `fail turns`.
        let world = ready(Os::Mac, shell, &[]);
        world.set("chats", BUSY_CHATS);
        let bin = listing(&world.bin(), true);
        let chat_list = format!("old-bastion --root {} chat list", world.root_text());
        let run = world.run(shell, "install", &[("PW_TURN_TRIES", "2"), ("PW_TURN_STEP", "5")]);
        assert_eq!(run.lines, ["wait 3", "wait 3", "fail turns"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
        assert_eq!(world.calls_of(&["sleep"]), ["sleep 5", "sleep 5"], "{}", run.show());
        assert_eq!(world.count(&chat_list), 3, "{}", run.show());
        assert_eq!(listing(&world.bin(), true), bin, "the programs were replaced: {}", run.show());
        assert!(world.calls_of(&["launchctl"]).is_empty(), "{}", run.show());

        // A turn that ends: one wait, then the install goes on.
        let world = ready(Os::Mac, shell, &[]);
        world.set("chats-1", "c1  running           0 wait   0 to approve  ws  a chat\n");
        let run = world.run(shell, "install", &[("PW_TURN_STEP", "5")]);
        assert_eq!(run.lines.first().map(String::as_str), Some("wait 1"), "{}", run.show());
        assert_eq!(run.without_waits(), INSTALLED, "{}", run.show());
        assert_eq!(world.calls_of(&["sleep"]), ["sleep 5"], "{}", run.show());

        // --now: no look at the turns.
        let world = ready(Os::Mac, shell, &[]);
        world.set("chats", BUSY_CHATS);
        let run = world.run(shell, "install", &[("PW_NOW", "1")]);
        assert_eq!(run.lines, INSTALLED, "{}", run.show());
        assert!(world.calls_of(&["old-bastion", "sleep"]).is_empty(), "{}", run.show());

        // A first install: no tool to ask.
        let world = ready(Os::Mac, shell, &[]);
        world.set("chats", BUSY_CHATS);
        fs::remove_file(world.bin().join("bastion")).expect("no old bastion");
        let run = world.run(shell, "install", &[]);
        assert_eq!(run.lines, INSTALLED, "{}", run.show());
    }
}

#[test]
fn e802_job_wait() {
    for shell in shells() {
        let world = ready(Os::Mac, shell, &[]);
        world.job(ENGINE);
        world.flag(&format!("stuck-{ENGINE}"));
        let run = world.run(shell, "install", &[("PW_JOB_TRIES", "3")]);
        assert_eq!(run.lines, ["step programs", "fail service"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
        assert_eq!(world.calls_of(&["sleep"]), ["sleep 0.1"; 3], "{}", run.show());
        assert_eq!(
            world.count(&format!("launchctl print gui/{}/{ENGINE}", world.uid)),
            4,
            "{}",
            run.show()
        );
        assert!(
            world.calls().iter().all(|call| !call.starts_with("launchctl bootstrap")),
            "{}",
            run.show()
        );
    }
}

#[test]
fn e802_engine_wait() {
    for shell in shells() {
        // An engine that never answers.
        let world = ready(Os::Mac, shell, &[]);
        world.set("doctor", "FAIL engine          the engine did not answer\n");
        let doctor = format!("new-bastion --root {} doctor", world.root_text());
        let run = world.run(shell, "install", &[("PW_ENGINE_TRIES", "3")]);
        assert_eq!(run.lines, ["step programs", "step services", "fail engine"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
        assert_eq!(world.calls_of(&["sleep"]), ["sleep 0.1"; 3], "{}", run.show());
        assert_eq!(world.count(&doctor), 4, "{}", run.show());

        // An engine that answers on the third look.
        let world = ready(Os::Mac, shell, &[]);
        world.set("doctor-1", "FAIL engine          the engine did not answer\n");
        world.set("doctor-2", "FAIL engine          the engine did not answer\n");
        let run = world.run(shell, "install", &[("PW_ENGINE_TRIES", "3")]);
        assert_eq!(run.lines, INSTALLED, "{}", run.show());
        assert_eq!(world.calls_of(&["sleep"]), ["sleep 0.1"; 2], "{}", run.show());

        // An engine with no Keeper.
        let world = ready(Os::Mac, shell, &[]);
        world.set(
            "doctor",
            "ok   engine          the engine answers a ping; build e802-build\nFAIL keeper          the Keeper did not answer\n",
        );
        let run = world.run(shell, "install", &[]);
        assert_eq!(
            run.lines,
            [
                "step programs",
                "step services",
                "check ok engine",
                "check FAIL keeper",
                "fail keeper"
            ],
            "{}",
            run.show()
        );
        assert_eq!(run.status, Some(1), "{}", run.show());
    }
}

#[test]
fn e802_remove_keeps_root() {
    for shell in shells() {
        for os in [Os::Mac, Os::Linux] {
            let world = ready(os, shell, &[]);
            world.set("linger", "yes\n");
            let run = world.run(shell, "install", &[]);
            assert_eq!(run.lines, INSTALLED, "{}", run.show());
            fs::write(world.root.join("projects/work.txt"), "the owner's work").expect("a file of the owner");
            let (folder, files, keeper, engine) = match os {
                Os::Mac => (
                    world.root.join("state/services"),
                    [format!("{ENGINE}.plist"), format!("{KEEPER}.plist")],
                    KEEPER,
                    ENGINE,
                ),
                Os::Linux => (
                    world.home.join(".config/systemd/user"),
                    [UNIT_ENGINE.to_string(), UNIT_KEEPER.to_string()],
                    UNIT_KEEPER,
                    UNIT_ENGINE,
                ),
            };
            let gone = ["state/services/", "state/service.json "];
            let mut root = listing(&world.root, false);
            root.retain(|entry| !gone.iter().any(|path| entry.starts_with(path)));
            world.clear_calls();

            let run = world.run(shell, "remove", &[]);

            assert_eq!(run.lines, ["step removed", "end ok"], "{}", run.show());
            let uid = world.uid;
            let expected = match os {
                Os::Mac => vec![
                    format!("launchctl bootout gui/{uid}/{keeper}"),
                    "sleep 2".to_string(),
                    format!("launchctl bootout gui/{uid}/{engine}"),
                ],
                Os::Linux => vec![
                    format!("systemctl --user disable --now {keeper}"),
                    "sleep 2".to_string(),
                    format!("systemctl --user disable --now {engine}"),
                    "systemctl --user daemon-reload".to_string(),
                ],
            };
            assert_eq!(
                world.calls_after_uname(),
                expected,
                "the Keeper first, the pause, then the engine: {}",
                run.show()
            );
            for file in &files {
                assert!(!folder.join(file).exists(), "{file} stayed: {}", run.show());
            }
            assert!(folder.is_dir(), "{}", run.show());
            assert!(!world.root.join("state/service.json").exists(), "{}", run.show());
            let mut after = listing(&world.root, false);
            after.retain(|entry| !gone.iter().any(|path| entry.starts_with(path)));
            assert_eq!(after, root, "the root changed: {}", run.show());
            assert!(world.jobs().is_empty() && world.units().is_empty(), "{}", run.show());
        }

        // A test install beside the stable one: the stable plists stay.
        let world = World::new(Os::Mac);
        fs::create_dir_all(world.root.join("state")).expect("a root");
        let agents = world.home.join("Library/LaunchAgents");
        fs::create_dir_all(&agents).expect("~/Library/LaunchAgents");
        for label in ["com.marclamy.bastion.engine", "com.marclamy.bastion.keeper", ENGINE, KEEPER] {
            fs::write(agents.join(format!("{label}.plist")), label).expect("a plist");
            world.job(label);
        }
        let run = world.run(shell, "remove", &[("PW_IN_ROOT", "0")]);
        assert_eq!(run.lines, ["step removed", "end ok"], "{}", run.show());
        assert_eq!(
            names_in(&agents),
            ["com.marclamy.bastion.engine.plist", "com.marclamy.bastion.keeper.plist"],
            "{}",
            run.show()
        );
        assert_eq!(
            world.jobs(),
            ["com.marclamy.bastion.engine", "com.marclamy.bastion.keeper"],
            "{}",
            run.show()
        );
    }
}

#[test]
fn e802_unknown_mode_fails() {
    for shell in shells() {
        let world = World::new(Os::Mac);
        let pwned = world.top.join("pwned");
        let touch = format!("probe$(touch {})", World::text(&pwned));
        let semicolon = format!("probe; touch {}", World::text(&pwned));
        for mode in ["nope", "", "PROBE", touch.as_str(), semicolon.as_str()] {
            world.clear_calls();
            let run = world.run(shell, mode, &[]);
            assert_eq!(run.lines, ["fail mode"], "{}", run.show());
            assert_eq!(run.status, Some(1), "{}", run.show());
            assert_eq!(world.calls(), ["uname -s", "uname -m"], "{}", run.show());
            assert!(!pwned.exists(), "the mode ran as a command: {}", run.show());
        }
    }
}

#[test]
fn e802_token_name_is_one_argument() {
    for shell in shells() {
        let world = World::new(Os::Mac);
        world.make_root(shell, &[]);
        world.old_install();
        let pwned = World::text(&world.top.join("pwned"));
        let quoted = format!("Marc's \"Mac\" $(touch {pwned}) `touch {pwned}` ; * \\ $HOME");
        // A name that starts with `-` comes after `--`: never an option of bastion.
        for name in [quoted.as_str(), "--help", "-x", "--"] {
            let run = world.run(shell, "token", &[("PW_NAME", name)]);
            assert_eq!(
                run.lines,
                [
                    "device d-e802",
                    "token 0000000000000000000000000000000000000000000000000000000000000000",
                    "end ok"
                ],
                "{}",
                run.show()
            );
            assert_eq!(
                read(&world.control.join("token-args")),
                format!("--root\n{}\ntoken\nnew\n--\n{name}\n", world.root_text()),
                "{}",
                run.show()
            );
            assert!(!world.top.join("pwned").exists(), "the name ran as a command: {}", run.show());
        }

        world.flag("token-fails");
        let run = world.run(shell, "token", &[("PW_NAME", "build-box")]);
        assert_eq!(run.lines, ["fail token"], "{}", run.show());
        assert_eq!(run.status, Some(1), "{}", run.show());
    }
}

/// The shell reads the script from its standard input. A program that the
/// script runs and that reads its own standard input must not eat the rest.
#[test]
fn e802_children_do_not_read_the_script() {
    for shell in shells() {
        let world = World::new(Os::Mac);
        world.flag("claude-reads-stdin");
        let run = world.run(shell, "probe", &[]);
        assert!(run.ok(), "{}", run.show());
        assert_eq!(run.value("engine"), Some("none"), "{}", run.show());
        assert_eq!(run.last(), "end ok", "{}", run.show());

        let world = ready(Os::Mac, shell, &[]);
        world.flag("doctor-reads-stdin");
        let run = world.run(shell, "install", &[]);
        assert_eq!(run.lines, INSTALLED, "{}", run.show());
    }
}
