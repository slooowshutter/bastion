//! Card E1903. The words of the health of a machine (CONTRACTS-8.md 19.2,
//! 19.3, 19.5): each problem with its fix, each setting that brings a Mac
//! back with why and what it costs, and why a restart is refused. Plain
//! short sentences: the app shows them as they come.

use bastion_core::limits::{
    AGENT_INIT_WAIT, DISK_LOW_BYTES, HOT_IN_DAYS_FROM, HOT_IN_HOURS_FROM, HOT_IN_WEEKS_FROM, HOT_PROCESS_CPU_PERCENT, HOT_PROCESS_FOR,
    MACHINE_DISK_MIN_BYTES, START_NEAR_LIMIT,
};
use bastion_protocol::pb;

use super::read::{AutoLogin, FileVault, Hot, Power};

const DAY_MS: u64 = 86_400_000;
const HOUR_MS: u64 = 3_600_000;

/// The pages of System Settings that the app on that Mac opens.
pub(crate) const USERS_PAGE: &str = "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension";
pub(crate) const FILEVAULT_PAGE: &str = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?FileVault";
pub(crate) const ENERGY_PAGE: &str = "x-apple.systempreferences:com.apple.Battery-Settings.extension";

const AUTO_LOGIN_WHERE: &str = "System Settings → Users & Groups → Automatically log in as";
const FILEVAULT_WHERE: &str = "System Settings → Privacy & Security → FileVault";
const POWER_WHERE: &str = "System Settings → Energy → Start up automatically after a power failure";

/// "3 hours", "12 days", "5 weeks": how long a run lasted, said roughly.
pub(crate) fn how_long(ms: u64) -> String {
    let plural = |count: u64, one: &str| {
        if count == 1 {
            format!("1 {one}")
        } else {
            format!("{count} {one}s")
        }
    };
    let from = |limit: std::time::Duration| ms >= limit.as_millis() as u64;
    if from(HOT_IN_WEEKS_FROM) {
        plural(ms / (7 * DAY_MS), "week")
    } else if from(HOT_IN_DAYS_FROM) {
        plural(ms / DAY_MS, "day")
    } else if from(HOT_IN_HOURS_FROM) {
        plural(ms / HOUR_MS, "hour")
    } else {
        "over an hour".to_string()
    }
}

/// A process of the system stuck at one CPU or more (19.2).
pub(crate) fn hot_line(hot: &Hot, now_ms: u64) -> pb::HealthLine {
    // A CPU counts from `HOT_PROCESS_CPU_PERCENT` of it: 190% is two.
    let cpus = (hot.percent + (100 - HOT_PROCESS_CPU_PERCENT)) / 100;
    let share = if cpus <= 1 {
        "all of one CPU".to_string()
    } else {
        format!("all of {cpus} CPUs")
    };
    let lasted = now_ms.saturating_sub(hot.since_ms).max(HOT_PROCESS_FOR.as_millis() as u64);
    pb::HealthLine {
        kind: "hot_process".to_string(),
        level: pb::HealthLevel::Problem as i32,
        text: format!("{} has used {share} for {}.", hot.name, how_long(lasted)),
        fix: "Restart this Mac.".to_string(),
    }
}

/// Whole gigabytes, rounded down.
fn gigabytes(bytes: u64) -> u64 {
    bytes / 1_000_000_000
}

/// The free disk of the root: a problem under `MACHINE_DISK_MIN_BYTES`, a
/// warning under `DISK_LOW_BYTES`.
pub(crate) fn disk_line(free: u64) -> Option<pb::HealthLine> {
    let (level, fix) = if free < MACHINE_DISK_MIN_BYTES {
        (pb::HealthLevel::Problem, "Free some space now: a full disk stops chats and builds.")
    } else if free < DISK_LOW_BYTES {
        (
            pb::HealthLevel::Warning,
            "Free some space soon: empty the Trash, or delete builds you do not need.",
        )
    } else {
        return None;
    };
    Some(pb::HealthLine {
        kind: "disk".to_string(),
        level: level as i32,
        text: format!("Only {} GB free on the disk.", gigabytes(free)),
        fix: fix.to_string(),
    })
}

/// macOS's own pressure level: 2 is a warning, 4 a problem.
pub(crate) fn memory_line(pressure: Option<u32>, free_percent: Option<u32>) -> Option<pb::HealthLine> {
    let free = free_percent.map(|percent| format!(" ({percent}% free)")).unwrap_or_default();
    let (level, text, fix) = match pressure? {
        2 => (
            pb::HealthLevel::Warning,
            format!("Memory is tight{free}."),
            "Quit the apps you do not use.",
        ),
        4 => (
            pb::HealthLevel::Problem,
            format!("Memory is under pressure{free}."),
            "Quit the apps you do not use, or restart this Mac.",
        ),
        _ => return None,
    };
    Some(pb::HealthLine {
        kind: "memory".to_string(),
        level: level as i32,
        text,
        fix: fix.to_string(),
    })
}

/// The name of an agent for people.
pub(crate) fn agent_name(agent: &str) -> String {
    match agent {
        "claude" => "Claude".to_string(),
        "codex" => "Codex".to_string(),
        "opencode" => "OpenCode".to_string(),
        other => other.to_string(),
    }
}

fn seconds(ms: u64) -> u64 {
    (ms + 500) / 1_000
}

/// The newest start of an agent since the machine started (19.2): a warning
/// at `START_NEAR_LIMIT` or more, a problem when it failed at the limit.
/// `hot` names a stuck process, which the fix then names.
pub(crate) fn start_line(newest: &pb::AccountStart, hot: Option<&str>) -> Option<pb::HealthLine> {
    let limit = AGENT_INIT_WAIT.as_secs();
    let agent = agent_name(&newest.agent);
    let on = if newest.account.is_empty() {
        String::new()
    } else {
        format!(" on account {}", newest.account)
    };
    let (level, text) = match newest.outcome.as_str() {
        "failed" if newest.total_ms >= AGENT_INIT_WAIT.as_millis() as u64 => (
            pb::HealthLevel::Problem,
            format!("{agent} did not start in {limit} s{on}: the chat failed."),
        ),
        "ok" if newest.total_ms >= START_NEAR_LIMIT.as_millis() as u64 => (
            pb::HealthLevel::Warning,
            format!("{agent} starts in {} s{on}, near the {limit} s limit.", seconds(newest.total_ms)),
        ),
        _ => return None,
    };
    let fix = match hot {
        Some(name) => format!("Restart this Mac: every start waits for {name}."),
        None => "Open the start of the last chat to see its slowest step.".to_string(),
    };
    Some(pb::HealthLine {
        kind: "agent_start".to_string(),
        level: level as i32,
        text,
        fix,
    })
}

/// "Log in by itself" (79.3).
pub(crate) fn auto_login_row(login: &AutoLogin, vault: &FileVault) -> pb::ComeBackSetting {
    let (state, value, why, good) = match login {
        AutoLogin::On(user) => (
            pb::ComeBackState::On,
            format!("On, as {user}"),
            "After a restart or a power cut, the session starts and Bastion runs with it.",
            true,
        ),
        AutoLogin::Off => (
            pb::ComeBackState::Off,
            "Off".to_string(),
            "After a restart, this Mac waits at the login window: nothing of Bastion runs until someone types the password.",
            false,
        ),
        AutoLogin::Unknown(why) => (pb::ComeBackState::Unknown, format!("Not known: {why}"), "", false),
    };
    let cost = match (login, vault.asks_at_start()) {
        (AutoLogin::On(_), _) => {
            "A person in front of this Mac gets in without its password. Lock the screen right after the login to keep it closed."
        }
        (_, true) => "macOS offers it only with FileVault off, and FileVault protects the files of a Mac that someone takes away.",
        (_, false) => "A person in front of this Mac gets in without its password, and a stolen Mac's files are less protected.",
    };
    pb::ComeBackSetting {
        id: "auto_login".to_string(),
        state: state as i32,
        title: "Log in by itself".to_string(),
        value,
        why: why.to_string(),
        cost: cost.to_string(),
        r#where: AUTO_LOGIN_WHERE.to_string(),
        settings_url: USERS_PAGE.to_string(),
        good,
    }
}

/// FileVault (79.3): with it on, a Mac cannot log in by itself.
pub(crate) fn filevault_row(vault: &FileVault) -> pb::ComeBackSetting {
    let (state, value, why, cost, good) = match vault {
        FileVault::Off => (
            pb::ComeBackState::Off,
            "Off".to_string(),
            "This Mac can log in by itself after a restart.",
            "The files of a Mac that someone takes away are less protected.",
            true,
        ),
        FileVault::Unknown(why) => (pb::ComeBackState::Unknown, format!("Not known: {why}"), "", "", false),
        on => (
            pb::ComeBackState::On,
            match on {
                FileVault::OnAtRestart => "Turns on at the next restart".to_string(),
                FileVault::Busy => "On, encrypting or decrypting now".to_string(),
                _ => "On".to_string(),
            },
            "After a restart, this Mac asks for its password before anything starts, so it cannot log in by itself.",
            "Turning it off lets this Mac log in by itself, but a stolen Mac's files are then less protected.",
            false,
        ),
    };
    pb::ComeBackSetting {
        id: "filevault".to_string(),
        state: state as i32,
        title: "FileVault".to_string(),
        value,
        why: why.to_string(),
        cost: cost.to_string(),
        r#where: FILEVAULT_WHERE.to_string(),
        settings_url: FILEVAULT_PAGE.to_string(),
        good,
    }
}

/// "Start after a power failure" (79.3): a MacBook has none, and its
/// battery covers a short cut.
pub(crate) fn power_row(power: Option<&Power>) -> pb::ComeBackSetting {
    let row = |state: pb::ComeBackState, value: &str, why: &str, place: bool, good: bool| pb::ComeBackSetting {
        id: "power_restart".to_string(),
        state: state as i32,
        title: "Start after a power failure".to_string(),
        value: value.to_string(),
        why: why.to_string(),
        cost: String::new(),
        r#where: if place { POWER_WHERE.to_string() } else { String::new() },
        settings_url: if place { ENERGY_PAGE.to_string() } else { String::new() },
        good,
    };
    match power.map(|power| power.autorestart) {
        Some(Some(true)) => row(
            pb::ComeBackState::On,
            "On",
            "This Mac starts by itself when the power comes back.",
            true,
            true,
        ),
        Some(Some(false)) => row(
            pb::ComeBackState::Off,
            "Off",
            "After a power cut, this Mac stays off until someone presses its power button.",
            true,
            false,
        ),
        Some(None) => row(
            pb::ComeBackState::NotOffered,
            "Not offered on a MacBook",
            "The battery covers a short cut.",
            false,
            true,
        ),
        None => row(pb::ComeBackState::Unknown, "Not known: pmset did not answer", "", false, false),
    }
}

/// "Never sleep while work runs" (79.3, note 51): held by Bastion, or by
/// the sleep setting of macOS.
pub(crate) fn sleep_row(power: Option<&Power>, mode: pb::KeepAwake, held: bool) -> pb::ComeBackSetting {
    let now = if held { ", holding now" } else { "" };
    let never = power.is_some_and(|power| power.sleep_disabled || power.sleep_minutes == Some(0));
    let (state, value, good) = match mode {
        pb::KeepAwake::Always => (pb::ComeBackState::On, format!("Kept awake by Bastion all the time{now}"), true),
        pb::KeepAwake::WhileWorkRuns | pb::KeepAwake::Unspecified => {
            (pb::ComeBackState::On, format!("Kept awake by Bastion while work runs{now}"), true)
        }
        pb::KeepAwake::Off if never => (pb::ComeBackState::On, "Never sleeps, by the setting of macOS".to_string(), true),
        pb::KeepAwake::Off => match power.and_then(|power| power.sleep_minutes) {
            Some(minutes) => (pb::ComeBackState::Off, format!("Sleeps after {minutes} minutes"), false),
            None => (pb::ComeBackState::Off, "Sleeps when macOS decides".to_string(), false),
        },
    };
    pb::ComeBackSetting {
        id: "sleep".to_string(),
        state: state as i32,
        title: "Never sleep while work runs".to_string(),
        value,
        why: "Your phone cannot wake a Mac that sleeps.".to_string(),
        cost: "None: the screen still turns off and locks as usual. A MacBook still sleeps when its lid closes.".to_string(),
        r#where: "Keep awake, on this page".to_string(),
        settings_url: String::new(),
        good,
    }
}

/// Why "Restart this Mac" is refused, and the fix; `None`: it is offered
/// (19.5). A Mac that would not log in by itself would stay at the login
/// window.
pub(crate) fn restart_refusal(os: &str, login: &AutoLogin, vault: &FileVault) -> Option<(String, String)> {
    let refused = |why: &str, fix: &str| Some((why.to_string(), fix.to_string()));
    if os != "macos" {
        return refused("Bastion restarts a Mac only.", "Restart this machine from its own terminal.");
    }
    if vault.asks_at_start() {
        return refused(
            "FileVault is on: after a restart this Mac asks for its password before anything starts, and Bastion would not come back.",
            "Restart it in front of the Mac, or turn FileVault off and \"Automatically log in as\" on.",
        );
    }
    match login {
        AutoLogin::On(_) => None,
        AutoLogin::Off => refused(
            "This Mac does not log in by itself: after a restart, Bastion would wait at the login window until someone types the password.",
            "Turn on System Settings → Users & Groups → Automatically log in as, then restart.",
        ),
        AutoLogin::Unknown(why) => Some((
            format!("Bastion could not read whether this Mac logs in by itself: {why}."),
            "Check System Settings → Users & Groups → Automatically log in as.".to_string(),
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e1903_how_long_says_hours_days_and_weeks() {
        assert_eq!(how_long(HOUR_MS + 1), "over an hour");
        assert_eq!(how_long(3 * HOUR_MS + 59 * 60_000), "3 hours");
        assert_eq!(how_long(2 * DAY_MS), "2 days");
        assert_eq!(how_long(13 * DAY_MS), "13 days");
        assert_eq!(how_long(130 * DAY_MS), "18 weeks");
    }

    #[test]
    fn e1903_a_hot_process_says_its_name_its_time_and_the_fix() {
        let hot = Hot {
            pid: 94,
            name: "fseventsd".to_string(),
            since_ms: 0,
            percent: 99,
        };
        let line = hot_line(&hot, 30 * DAY_MS);
        assert_eq!(line.text, "fseventsd has used all of one CPU for 4 weeks.");
        assert_eq!(line.fix, "Restart this Mac.");
        assert_eq!(line.level, pb::HealthLevel::Problem as i32);
        let two = Hot { percent: 195, ..hot };
        assert_eq!(hot_line(&two, 3 * HOUR_MS).text, "fseventsd has used all of 2 CPUs for 3 hours.");
    }

    #[test]
    fn e1903_disk_memory_and_start_lines_at_their_limits() {
        assert!(disk_line(DISK_LOW_BYTES).is_none());
        let low = disk_line(DISK_LOW_BYTES - 1).expect("low");
        assert_eq!(
            (low.level, low.text.as_str()),
            (pb::HealthLevel::Warning as i32, "Only 29 GB free on the disk.")
        );
        assert_eq!(
            disk_line(MACHINE_DISK_MIN_BYTES - 1).expect("full").level,
            pb::HealthLevel::Problem as i32
        );
        assert!(memory_line(Some(1), Some(60)).is_none());
        assert_eq!(
            memory_line(Some(4), Some(5)).expect("pressure").text,
            "Memory is under pressure (5% free)."
        );
        assert_eq!(memory_line(Some(2), None).expect("tight").text, "Memory is tight.");
        let start = |outcome: &str, total_ms: u64| pb::AccountStart {
            agent: "claude".to_string(),
            account: "b".to_string(),
            outcome: outcome.to_string(),
            total_ms,
            started_ms: 0,
        };
        let near = START_NEAR_LIMIT.as_millis() as u64;
        assert!(start_line(&start("ok", near - 1), None).is_none());
        let slow = start_line(&start("ok", 41_200), Some("fseventsd")).expect("slow");
        assert_eq!(slow.text, "Claude starts in 41 s on account b, near the 60 s limit.");
        assert_eq!(slow.fix, "Restart this Mac: every start waits for fseventsd.");
        let failed = start_line(&start("failed", 60_000), None).expect("failed");
        assert_eq!(
            (failed.level, failed.text.as_str()),
            (
                pb::HealthLevel::Problem as i32,
                "Claude did not start in 60 s on account b: the chat failed."
            )
        );
        assert!(
            start_line(&start("failed", 2_000), None).is_none(),
            "a quick failure is not about time"
        );
    }

    #[test]
    fn e1903_come_back_rows_say_on_off_why_and_the_cost() {
        let off = auto_login_row(&AutoLogin::Off, &FileVault::Off);
        assert_eq!(
            (off.state, off.value.as_str(), off.good),
            (pb::ComeBackState::Off as i32, "Off", false)
        );
        assert!(off.cost.contains("stolen Mac's files are less protected"), "{}", off.cost);
        assert_eq!(off.r#where, AUTO_LOGIN_WHERE);
        let blocked = auto_login_row(&AutoLogin::Off, &FileVault::On);
        assert!(blocked.cost.starts_with("macOS offers it only with FileVault off"));
        let on = auto_login_row(&AutoLogin::On("marc".to_string()), &FileVault::Off);
        assert_eq!((on.value.as_str(), on.good), ("On, as marc", true));
        let macbook = power_row(Some(&Power::default()));
        assert_eq!(
            (macbook.state, macbook.value.as_str(), macbook.why.as_str(), macbook.good),
            (
                pb::ComeBackState::NotOffered as i32,
                "Not offered on a MacBook",
                "The battery covers a short cut.",
                true
            )
        );
        assert!(macbook.settings_url.is_empty());
        let mini = power_row(Some(&Power {
            autorestart: Some(true),
            ..Power::default()
        }));
        assert_eq!(
            (mini.state, mini.settings_url.as_str()),
            (pb::ComeBackState::On as i32, ENERGY_PAGE)
        );
        assert!(!filevault_row(&FileVault::On).good);
        let held = sleep_row(Some(&Power::default()), pb::KeepAwake::WhileWorkRuns, true);
        assert_eq!(held.value, "Kept awake by Bastion while work runs, holding now");
        let sleeps = sleep_row(
            Some(&Power {
                sleep_minutes: Some(10),
                ..Power::default()
            }),
            pb::KeepAwake::Off,
            false,
        );
        assert_eq!((sleeps.value.as_str(), sleeps.good), ("Sleeps after 10 minutes", false));
    }

    #[test]
    fn e1903_restart_is_refused_without_automatic_login_with_the_reason_and_the_fix() {
        let (why, fix) = restart_refusal("macos", &AutoLogin::Off, &FileVault::Off).expect("refused");
        assert!(why.starts_with("This Mac does not log in by itself"), "{why}");
        assert!(fix.contains("Automatically log in as"), "{fix}");
        assert!(restart_refusal("macos", &AutoLogin::On("marc".to_string()), &FileVault::Off).is_none());
        let (vault, _) = restart_refusal("macos", &AutoLogin::On("marc".to_string()), &FileVault::On).expect("FileVault");
        assert!(vault.starts_with("FileVault is on"));
        assert_eq!(
            restart_refusal("linux", &AutoLogin::Off, &FileVault::Off).map(|(why, _)| why),
            Some("Bastion restarts a Mac only.".to_string())
        );
        let (unknown, _) = restart_refusal("macos", &AutoLogin::Unknown("no access".to_string()), &FileVault::Off).expect("unknown");
        assert_eq!(unknown, "Bastion could not read whether this Mac logs in by itself: no access.");
    }
}
