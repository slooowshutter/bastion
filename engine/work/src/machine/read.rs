//! Card E1903. What the engine reads of its machine, as pure functions of
//! the text that the system prints (CONTRACTS-8.md 19.2, 19.3): `sysctl`,
//! `ps`, `pmset -g`, `fdesetup status`, the automatic login of `defaults`,
//! and on Linux `/proc/stat` and `/proc/meminfo`. And the hot rule over the
//! samples of `ps` (19.2).

use std::collections::HashMap;

use pitwall_core::limits::{HOT_PROCESS_CPU_PERCENT, HOT_PROCESS_FOR, SYSTEM_UID_BELOW};

/// The arguments of `ps` for one sample: every process, with no header.
pub(crate) const PS_ARGS: [&str; 3] = ["-A", "-o", "pid=,pgid=,tpgid=,uid=,time=,etime=,comm="];

/// The folders of the programs of the system on macOS. A program there is a
/// process of the system whatever its user.
const SYSTEM_FOLDERS: [&str; 4] = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"];

/// One process of a sample of `ps` (`PS_ARGS`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Proc {
    pub pid: u32,
    pub pgid: u32,
    /// The foreground process group of its terminal: 0 (macOS) or -1
    /// (Linux) when it has none.
    pub tpgid: i64,
    pub uid: u32,
    /// The CPU time it used, in milliseconds.
    pub cpu_ms: u64,
    /// The time since it started, in milliseconds.
    pub age_ms: u64,
    /// Its program: a path on macOS, a name on Linux.
    pub command: String,
}

impl Proc {
    /// The name of its program: the last part of the path.
    pub fn name(&self) -> &str {
        self.command.rsplit('/').next().unwrap_or(&self.command)
    }

    /// A process of the system: not the kernel (pid 0), and run by a user of
    /// the system, or a program of the system's folders.
    pub fn is_system(&self) -> bool {
        self.pid > 0 && (self.uid < SYSTEM_UID_BELOW || SYSTEM_FOLDERS.iter().any(|folder| self.command.starts_with(folder)))
    }

    /// Its terminal runs a command in the foreground: the foreground group is
    /// another group than its own.
    pub fn runs_a_command(&self) -> bool {
        self.tpgid > 0 && self.tpgid != i64::from(self.pgid)
    }
}

/// The processes of a sample of `ps` (`PS_ARGS`). A line that does not read
/// is left out.
pub(crate) fn processes(text: &str) -> Vec<Proc> {
    text.lines().filter_map(process).collect()
}

fn process(line: &str) -> Option<Proc> {
    let mut rest = line.trim_start();
    let mut field = || {
        let end = rest.find(char::is_whitespace)?;
        let (value, after) = rest.split_at(end);
        rest = after.trim_start();
        Some(value)
    };
    let pid = field()?.parse().ok()?;
    let pgid = field()?.parse().ok()?;
    let tpgid = field()?.parse().ok()?;
    let uid = field()?.parse().ok()?;
    let cpu_ms = clock_ms(field()?)?;
    let age_ms = clock_ms(field()?)?;
    // The program is the rest: a path of macOS can hold spaces.
    let command = rest.trim_end();
    if command.is_empty() {
        return None;
    }
    Some(Proc {
        pid,
        pgid,
        tpgid,
        uid,
        cpu_ms,
        age_ms,
        command: command.to_string(),
    })
}

/// A time of `ps` in milliseconds: `[dd-][hh:]mm:ss[.ff]`. macOS prints the
/// CPU time as minutes and seconds, the minutes past 59 ("42360:05.12").
pub(crate) fn clock_ms(text: &str) -> Option<u64> {
    let (days, clock) = match text.split_once('-') {
        Some((days, clock)) => (days.parse::<u64>().ok()?, clock),
        None => (0, text),
    };
    let parts: Vec<&str> = clock.split(':').collect();
    let (hours, minutes, seconds) = match parts.as_slice() {
        [h, m, s] => (h.parse::<u64>().ok()?, m.parse::<u64>().ok()?, *s),
        [m, s] => (0, m.parse::<u64>().ok()?, *s),
        [s] => (0, 0, *s),
        _ => return None,
    };
    let (whole, fraction) = seconds.split_once('.').unwrap_or((seconds, ""));
    let whole: u64 = whole.parse().ok()?;
    // Hundredths on macOS; any count of digits reads as a fraction.
    let millis = match fraction {
        "" => 0,
        digits => {
            let three: String = digits.chars().chain("000".chars()).take(3).collect();
            three.parse::<u64>().ok()?
        }
    };
    Some((((days * 24 + hours) * 60 + minutes) * 60 + whole) * 1_000 + millis)
}

/// One process of the system that used at least `HOT_PROCESS_CPU_PERCENT`
/// of one CPU since `since_ms`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Hot {
    pub pid: u32,
    pub name: String,
    pub since_ms: u64,
    /// Its share of one CPU over the last two samples, in percent (100: one CPU).
    pub percent: u64,
}

/// What the hot rule keeps of a process between two samples.
#[derive(Debug, Clone)]
struct Seen {
    at_ms: u64,
    cpu_ms: u64,
    age_ms: u64,
    command: String,
}

/// The hot rule (CONTRACTS-8.md 19.2). It keeps only the last sample and
/// the start of each hot run: a process of the system is hot from the
/// first of a run of samples in which it used at least
/// `HOT_PROCESS_CPU_PERCENT` of one CPU, and a problem once that run is
/// `HOT_PROCESS_FOR` long. A process seen for the first time counts its
/// whole life: hot since its start when it used that share of one CPU all
/// its life, and lived that long.
#[derive(Debug, Default)]
pub(crate) struct HotWatch {
    last: HashMap<u32, Seen>,
    runs: HashMap<u32, Hot>,
    sampled_ms: Option<u64>,
}

impl HotWatch {
    /// Takes a sample of `ps` made at `at_ms`.
    pub fn sample(&mut self, at_ms: u64, processes: &[Proc]) {
        let mut seen = HashMap::new();
        for process in processes.iter().filter(|process| process.is_system()) {
            let before = self.last.get(&process.pid).filter(|before| {
                // The same process: the same program, older, with more CPU time.
                // A process ID given again is younger.
                before.command == process.command && process.age_ms >= before.age_ms && process.cpu_ms >= before.cpu_ms
            });
            let (share, since) = match before {
                Some(before) if at_ms > before.at_ms => ((process.cpu_ms - before.cpu_ms) * 100 / (at_ms - before.at_ms), before.at_ms),
                Some(_) => (0, at_ms),
                None if process.age_ms >= HOT_PROCESS_FOR.as_millis() as u64 => {
                    (process.cpu_ms * 100 / process.age_ms, at_ms.saturating_sub(process.age_ms))
                }
                None => (0, at_ms),
            };
            if share >= HOT_PROCESS_CPU_PERCENT {
                let run = self.runs.entry(process.pid).or_insert_with(|| Hot {
                    pid: process.pid,
                    name: process.name().to_string(),
                    since_ms: since,
                    percent: share,
                });
                run.percent = share;
            } else {
                self.runs.remove(&process.pid);
            }
            seen.insert(
                process.pid,
                Seen {
                    at_ms,
                    cpu_ms: process.cpu_ms,
                    age_ms: process.age_ms,
                    command: process.command.clone(),
                },
            );
        }
        self.runs.retain(|pid, _| seen.contains_key(pid));
        self.last = seen;
        self.sampled_ms = Some(at_ms);
    }

    /// When the last sample was taken. `None`: never.
    pub fn sampled_ms(&self) -> Option<u64> {
        self.sampled_ms
    }

    /// The processes hot for `HOT_PROCESS_FOR` or longer at `now_ms`, the
    /// longest first.
    pub fn hot(&self, now_ms: u64) -> Vec<Hot> {
        let mut hot: Vec<Hot> = self
            .runs
            .values()
            .filter(|run| now_ms.saturating_sub(run.since_ms) >= HOT_PROCESS_FOR.as_millis() as u64)
            .cloned()
            .collect();
        hot.sort_by(|a, b| a.since_ms.cmp(&b.since_ms).then_with(|| a.name.cmp(&b.name)));
        hot
    }
}

/// The arguments of `sysctl` for the health: the boot time, the free
/// memory in percent, and macOS's own pressure level.
pub(crate) const SYSCTL_ARGS: [&str; 4] = [
    "-n",
    "kern.boottime",
    "kern.memorystatus_level",
    "kern.memorystatus_vm_pressure_level",
];

/// What `sysctl` (`SYSCTL_ARGS`) or `/proc` says of the machine.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(crate) struct System {
    pub boot_ms: Option<u64>,
    pub memory_free_percent: Option<u32>,
    /// macOS: 1 normal, 2 warning, 4 critical. `None` on Linux.
    pub pressure: Option<u32>,
}

/// The three lines of `sysctl -n` (`SYSCTL_ARGS`): `{ sec = 1795346923,
/// usec = 449945 } Sun Nov 22 12:28:43 2026`, then two numbers.
pub(crate) fn sysctl(text: &str) -> System {
    let mut lines = text.lines();
    let boot_ms = lines.next().and_then(boot_time);
    let number = |line: Option<&str>| line.and_then(|line| line.trim().parse::<u32>().ok());
    let memory_free_percent = number(lines.next()).filter(|percent| *percent <= 100);
    let pressure = number(lines.next());
    System {
        boot_ms,
        memory_free_percent,
        pressure,
    }
}

fn boot_time(line: &str) -> Option<u64> {
    let value = |name: &str| -> Option<u64> {
        let start = line.find(&format!("{name} = "))? + name.len() + 3;
        let digits: String = line[start..].chars().take_while(char::is_ascii_digit).collect();
        digits.parse().ok()
    };
    let seconds = value("sec")?;
    Some(seconds * 1_000 + value("usec").unwrap_or(0) / 1_000)
}

/// Linux: the boot time of `/proc/stat` (`btime <seconds>`) and the free
/// memory of `/proc/meminfo` (`MemAvailable` of `MemTotal`).
pub(crate) fn linux(stat: &str, meminfo: &str) -> System {
    let boot_ms = stat
        .lines()
        .find_map(|line| line.strip_prefix("btime "))
        .and_then(|seconds| seconds.trim().parse::<u64>().ok())
        .map(|seconds| seconds * 1_000);
    let kilobytes = |name: &str| {
        meminfo
            .lines()
            .find_map(|line| line.strip_prefix(name))
            .and_then(|rest| rest.trim_start_matches(':').split_whitespace().next())
            .and_then(|value| value.parse::<u64>().ok())
    };
    let memory_free_percent = match (kilobytes("MemAvailable"), kilobytes("MemTotal")) {
        (Some(free), Some(total)) if total > 0 && free <= total => u32::try_from(free * 100 / total).ok(),
        _ => None,
    };
    System {
        boot_ms,
        memory_free_percent,
        pressure: None,
    }
}

/// The settings of `pmset -g` that bring a Mac back or keep it awake.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub(crate) struct Power {
    /// `autorestart`: `None` when `pmset` does not list it (a MacBook).
    pub autorestart: Option<bool>,
    /// `sleep`, in minutes: 0 is never.
    pub sleep_minutes: Option<u32>,
    /// What prevents sleep now, as `pmset` names it ("caffeinate", "powerd").
    pub sleep_held_by: Vec<String>,
    /// `SleepDisabled 1`: sleep is off for the whole system.
    pub sleep_disabled: bool,
}

/// `pmset -g`: a line per setting, its name then its value, with a note in
/// brackets after some ("sleep 0 (sleep prevented by caffeinate, powerd)").
pub(crate) fn pmset(text: &str) -> Power {
    let mut power = Power::default();
    for line in text.lines() {
        let line = line.trim();
        let mut words = line.split_whitespace();
        let (Some(name), Some(value)) = (words.next(), words.next()) else {
            continue;
        };
        match name {
            "autorestart" => power.autorestart = Some(value == "1"),
            "SleepDisabled" => power.sleep_disabled = value == "1",
            "sleep" => {
                power.sleep_minutes = value.parse().ok();
                if let Some(note) = line.split_once("prevented by").map(|(_, names)| names) {
                    power.sleep_held_by = note
                        .trim_end_matches(')')
                        .split(',')
                        .map(|name| name.trim().to_string())
                        .filter(|name| !name.is_empty())
                        .fold(Vec::new(), |mut names, name| {
                            if !names.contains(&name) {
                                names.push(name);
                            }
                            names
                        });
                }
            }
            _ => {}
        }
    }
    power
}

/// What `fdesetup status` says of FileVault.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum FileVault {
    On,
    Off,
    /// "FileVault is Off, but will be enabled after the next restart."
    OnAtRestart,
    /// It encrypts or decrypts now: on until that ends.
    Busy,
    /// The text, or why it could not be read.
    Unknown(String),
}

impl FileVault {
    /// After a restart the Mac asks for its password before anything starts.
    pub fn asks_at_start(&self) -> bool {
        matches!(self, FileVault::On | FileVault::OnAtRestart | FileVault::Busy)
    }
}

pub(crate) fn fdesetup(text: &str) -> FileVault {
    let first = text.lines().map(str::trim).find(|line| !line.is_empty()).unwrap_or("");
    if first.starts_with("FileVault is Off, but will be enabled") {
        FileVault::OnAtRestart
    } else if first.starts_with("FileVault is On") {
        FileVault::On
    } else if first.starts_with("FileVault is Off") {
        FileVault::Off
    } else if first.starts_with("Encryption in progress") || first.starts_with("Decryption in progress") {
        FileVault::Busy
    } else if first.is_empty() {
        FileVault::Unknown("fdesetup printed nothing".to_string())
    } else {
        FileVault::Unknown(first.to_string())
    }
}

/// What `defaults read /Library/Preferences/com.apple.loginwindow
/// autoLoginUser` says: the user that logs in by itself.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum AutoLogin {
    On(String),
    Off,
    /// Why it could not be read.
    Unknown(String),
}

/// The status, the output and the errors of `defaults read`: status 0 with a
/// name is on; "does not exist" is off.
pub(crate) fn auto_login(code: Option<i32>, stdout: &str, stderr: &str) -> AutoLogin {
    let user = stdout.trim();
    match code {
        Some(0) if !user.is_empty() => AutoLogin::On(user.to_string()),
        Some(0) => AutoLogin::Off,
        _ if stderr.contains("does not exist") => AutoLogin::Off,
        Some(code) => AutoLogin::Unknown(format!(
            "defaults ended with status {code}: {}",
            stderr.lines().map(str::trim).rfind(|line| !line.is_empty()).unwrap_or("no text")
        )),
        None => AutoLogin::Unknown("defaults ended with no status".to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HOUR: u64 = 3_600_000;

    /// A `ps` sample of a MacBook: fseventsd of 130 days, a user build, a
    /// shell that runs a command and one that waits.
    const PS: &str = "    1     1    0     0  72:34.14 03-05:33:43 /sbin/launchd
  343   343    0     0 42360:05.12 130-02:00:00 /System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/FSEvents.framework/Versions/A/Support/fseventsd
21433 21401    0   501  90:40.44    16:35:21 /Applications/Conductor.app/Contents/Frameworks/Conductor Helper (Renderer).app/Contents/MacOS/Conductor Helper (Renderer)
 1313  1313 1400   501   0:00.30       02:09 /bin/zsh
 1320  1320 1320   501   0:00.10       01:00 /bin/zsh
    0     0    0     0 999:00.00 03-05:33:50 kernel_task
";

    #[test]
    fn e1903_ps_reads_each_process_with_its_times_and_a_path_with_spaces() {
        let list = processes(PS);
        assert_eq!(list.len(), 6);
        let fsevents = &list[1];
        assert_eq!((fsevents.pid, fsevents.uid, fsevents.name()), (343, 0, "fseventsd"));
        assert_eq!(fsevents.cpu_ms, (42_360 * 60 + 5) * 1_000 + 120);
        assert_eq!(fsevents.age_ms, ((130 * 24 + 2) * 60 * 60) * 1_000);
        assert!(fsevents.is_system());
        let helper = &list[2];
        assert_eq!(helper.name(), "Conductor Helper (Renderer)");
        assert_eq!(helper.age_ms, ((16 * 60 + 35) * 60 + 21) * 1_000);
        assert!(!helper.is_system(), "a program of the owner is not the system's");
        assert!(list[3].runs_a_command(), "its terminal's foreground group is another");
        assert!(!list[4].runs_a_command(), "the shell is the foreground group");
        assert!(!list[5].is_system(), "the kernel is left out");
        assert!(processes("  12 not-a-number\n\n").is_empty());
    }

    #[test]
    fn e1903_clock_reads_the_forms_of_macos_and_linux() {
        assert_eq!(clock_ms("410:43.99"), Some((410 * 60 + 43) * 1_000 + 990));
        assert_eq!(clock_ms("02:09"), Some(129_000));
        assert_eq!(clock_ms("16:35:21"), Some(((16 * 60 + 35) * 60 + 21) * 1_000));
        assert_eq!(clock_ms("03-05:26:54"), Some((((3 * 24 + 5) * 60 + 26) * 60 + 54) * 1_000));
        assert_eq!(clock_ms("00:00:01"), Some(1_000));
        assert_eq!(clock_ms("x:01"), None);
        assert_eq!(clock_ms("1:2:3:4"), None);
    }

    fn proc(pid: u32, cpu_ms: u64, age_ms: u64) -> Proc {
        Proc {
            pid,
            pgid: pid,
            tpgid: 0,
            uid: 0,
            cpu_ms,
            age_ms,
            command: "/System/Library/Frameworks/CoreServices.framework/Support/fseventsd".to_string(),
        }
    }

    #[test]
    fn e1903_hot_rule_needs_a_full_hour_of_samples_at_90_percent() {
        let mut watch = HotWatch::default();
        let step = 3 * 60_000;
        // Born at the start of the watch: no life of its own to count.
        let (mut cpu, mut age, mut at) = (0, 60_000, 10 * HOUR);
        watch.sample(at, &[proc(343, cpu, age)]);
        assert!(watch.hot(at).is_empty());
        // 95% of one CPU for 57 minutes: hot, not yet a problem.
        for _ in 0..19 {
            (cpu, age, at) = (cpu + step * 95 / 100, age + step, at + step);
            watch.sample(at, &[proc(343, cpu, age)]);
        }
        assert!(watch.hot(at).is_empty(), "57 minutes is not an hour");
        (cpu, age, at) = (cpu + step * 95 / 100, age + step, at + step);
        watch.sample(at, &[proc(343, cpu, age)]);
        let hot = watch.hot(at);
        assert_eq!(hot.len(), 1);
        assert_eq!(
            (hot[0].name.as_str(), hot[0].since_ms, hot[0].percent),
            ("fseventsd", 10 * HOUR, 95)
        );
        // One sample at 50% ends the run; the next run starts again.
        (cpu, age, at) = (cpu + step / 2, age + step, at + step);
        watch.sample(at, &[proc(343, cpu, age)]);
        assert!(watch.hot(at + HOUR).is_empty());
    }

    #[test]
    fn e1903_hot_rule_counts_the_life_of_a_process_seen_first_and_forgets_a_reused_id() {
        let mut watch = HotWatch::default();
        let now = 1_000 * HOUR;
        // 99% of one CPU for two hours of life: hot since its start.
        watch.sample(now, &[proc(94, 2 * HOUR * 99 / 100, 2 * HOUR)]);
        assert_eq!(watch.hot(now)[0].since_ms, now - 2 * HOUR);
        // The same ID, a new process (younger): not the same run.
        watch.sample(now + 60_000, &[proc(94, 1_000, 30_000)]);
        assert!(watch.hot(now + 60_000).is_empty());
        // 99% for 59 minutes of life: not counted.
        let mut fresh = HotWatch::default();
        fresh.sample(now, &[proc(95, 59 * 60_000 * 99 / 100, 59 * 60_000)]);
        assert!(fresh.hot(now).is_empty());
        // A program of the owner is never hot.
        let mut owner = HotWatch::default();
        let mut build = proc(96, 3 * HOUR, 3 * HOUR);
        (build.uid, build.command) = (501, "/Users/marc/.cargo/bin/cargo".to_string());
        owner.sample(now, &[build]);
        assert!(owner.hot(now).is_empty());
        assert_eq!(owner.sampled_ms(), Some(now));
    }

    #[test]
    fn e1903_sysctl_reads_the_boot_time_and_the_memory() {
        let text = "{ sec = 1795346923, usec = 449945 } Sun Nov 22 12:28:43 2026\n58\n1\n";
        assert_eq!(
            sysctl(text),
            System {
                boot_ms: Some(1_795_346_923_449),
                memory_free_percent: Some(58),
                pressure: Some(1)
            }
        );
        assert_eq!(sysctl("garbage"), System::default());
        let linux = linux(
            "cpu 1 2 3\nbtime 1795346923\n",
            "MemTotal: 1000 kB\nMemFree: 10 kB\nMemAvailable: 250 kB\n",
        );
        assert_eq!(
            (linux.boot_ms, linux.memory_free_percent, linux.pressure),
            (Some(1_795_346_923_000), Some(25), None)
        );
    }

    /// `pmset -g` of the MacBook of 22 Nov: no `autorestart`, sleep held by caffeinate.
    const PMSET_MACBOOK: &str = "System-wide power settings:
 SleepDisabled\t\t0
Currently in use:
 standby              1
 Sleep On Power Button 1
 hibernatefile        /var/vm/sleepimage
 powernap             1
 networkoversleep     0
 disksleep            10
 sleep                0 (sleep prevented by caffeinate, coreaudiod, coreaudiod, powerd)
 hibernatemode        3
 ttyskeepawake        1
 displaysleep         10
 tcpkeepalive         1
 womp                 1
";

    /// `pmset -g` of a Mac mini that starts after a power failure and sleeps after 30 minutes.
    const PMSET_MINI: &str = "System-wide power settings:
Currently in use:
 standby              0
 Sleep On Power Button 1
 autorestart          1
 powernap             1
 disksleep            10
 sleep                30
 displaysleep         10
 womp                 1
";

    #[test]
    fn e1903_pmset_of_a_macbook_has_no_power_restart() {
        let power = pmset(PMSET_MACBOOK);
        assert_eq!(power.autorestart, None, "a MacBook has no autorestart");
        assert_eq!(power.sleep_minutes, Some(0));
        assert_eq!(power.sleep_held_by, ["caffeinate", "coreaudiod", "powerd"]);
        assert!(!power.sleep_disabled);
        let mini = pmset(PMSET_MINI);
        assert_eq!((mini.autorestart, mini.sleep_minutes), (Some(true), Some(30)));
        assert!(mini.sleep_held_by.is_empty());
        assert_eq!(pmset(" autorestart 0\n SleepDisabled 1\n").autorestart, Some(false));
        assert!(pmset(" SleepDisabled 1\n").sleep_disabled);
    }

    #[test]
    fn e1903_fdesetup_reads_each_state() {
        assert_eq!(fdesetup("FileVault is On.\n"), FileVault::On);
        assert_eq!(fdesetup("FileVault is Off.\n"), FileVault::Off);
        assert_eq!(
            fdesetup("FileVault is Off, but will be enabled after the next restart.\n"),
            FileVault::OnAtRestart
        );
        assert_eq!(fdesetup("Encryption in progress: Percent completed = 12.3\n"), FileVault::Busy);
        assert!(FileVault::OnAtRestart.asks_at_start() && FileVault::Busy.asks_at_start() && !FileVault::Off.asks_at_start());
        assert_eq!(fdesetup(""), FileVault::Unknown("fdesetup printed nothing".to_string()));
    }

    #[test]
    fn e1903_the_automatic_login_reads_on_off_and_unknown() {
        assert_eq!(auto_login(Some(0), "marc\n", ""), AutoLogin::On("marc".to_string()));
        let missing = "2026-11-22 12:00:00.000 defaults[1:2] \nThe domain/default pair of (/Library/Preferences/com.apple.loginwindow, autoLoginUser) does not exist\n";
        assert_eq!(auto_login(Some(1), "", missing), AutoLogin::Off);
        assert_eq!(
            auto_login(Some(2), "", "no access\n"),
            AutoLogin::Unknown("defaults ended with status 2: no access".to_string())
        );
        assert!(matches!(auto_login(None, "", ""), AutoLogin::Unknown(_)));
    }
}
