//! Card E1903. A server Mac that comes back by itself (CONTRACTS-8.md
//! section 19; docs/TODO.md 79 and the row "Keep this Mac awake" of
//! section 2): the health of the engine's own machine (`read_machine_health`),
//! "Keep this Mac awake" (`set_keep_awake`, and `caffeinate` held while
//! work runs), and "Restart this Mac" (`restart_machine`, `cancel_restart`).
//!
//! The engine reads its machine with no password: `sysctl`, `ps`, `pmset -g`,
//! `fdesetup status` and the automatic login of loginwindow. Every program
//! runs through a `MachineRunner`; a test gives its own.

mod access;
mod facts;
mod load;
mod read;
mod restart;
mod runner;
mod words;

use std::path::PathBuf;
use std::sync::{Arc, Mutex, Weak};

use bastion_core::EngineError;
use bastion_core::limits::{HEALTH_STARTS_READ, HOT_SAMPLE_EVERY, KEEP_AWAKE_CHECK_EVERY};
use bastion_protocol::pb;
use tokio::sync::Mutex as AsyncMutex;

use self::read::{AutoLogin, FileVault, HotWatch, Power, Proc, System};
use self::restart::{RestartSlot, RestartWaits};
use self::runner::SystemRunner;
use self::runner::{AwakeHold, MachineRunner};
use crate::engine::{Engine, Inner, now_ms};

const DEFAULTS: &str = "/usr/bin/defaults";
const FDESETUP: &str = "/usr/bin/fdesetup";
const PMSET: &str = "/usr/bin/pmset";
const SYSCTL: &str = "/usr/sbin/sysctl";
const LOGIN_ARGS: [&str; 3] = ["read", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser"];

/// What the engine keeps of its machine. One for each engine.
pub(crate) struct Machine {
    runner: Mutex<Arc<dyn MachineRunner>>,
    /// The setting of `state/machine.json`, read at the start.
    keep_awake: Mutex<pb::KeepAwake>,
    /// `caffeinate` while it runs.
    hold: Mutex<Option<Box<dyn AwakeHold>>>,
    hot: Mutex<HotWatch>,
    load: Mutex<load::History>,
    restart: RestartSlot,
    restart_waits: Mutex<RestartWaits>,
    /// One look at "Keep awake" at a time: the loop's and `set_keep_awake`'s.
    awake_line: AsyncMutex<()>,
    /// One write or read of `state/machine.json` at a time, with its value
    /// in memory: the file and the memory say the same.
    file_line: AsyncMutex<()>,
    /// One sample of `ps` at a time.
    sample_line: AsyncMutex<()>,
}

impl Default for Machine {
    fn default() -> Machine {
        Machine {
            runner: Mutex::new(Arc::new(SystemRunner)),
            keep_awake: Mutex::new(pb::KeepAwake::WhileWorkRuns),
            hold: Mutex::new(None),
            hot: Mutex::new(HotWatch::default()),
            load: Mutex::default(),
            restart: Arc::default(),
            restart_waits: Mutex::new(RestartWaits::default()),
            awake_line: AsyncMutex::new(()),
            file_line: AsyncMutex::new(()),
            sample_line: AsyncMutex::new(()),
        }
    }
}

impl Machine {
    fn live_hold(&self) -> std::sync::MutexGuard<'_, Option<Box<dyn AwakeHold>>> {
        let mut hold = crate::helpers::lock(&self.hold);
        if hold.as_mut().is_some_and(|held| !held.alive()) {
            *hold = None;
        }
        hold
    }
}

/// `state/machine.json`.
#[derive(Debug, Default, serde::Serialize, serde::Deserialize)]
struct MachineFile {
    /// "off", "while_work_runs" or "always".
    #[serde(default, skip_serializing_if = "Option::is_none")]
    keep_awake: Option<String>,
}

fn mode_name(mode: pb::KeepAwake) -> &'static str {
    match mode {
        pb::KeepAwake::Off => "off",
        pb::KeepAwake::Always => "always",
        pb::KeepAwake::WhileWorkRuns | pb::KeepAwake::Unspecified => "while_work_runs",
    }
}

fn mode_of(name: &str) -> Option<pb::KeepAwake> {
    match name {
        "off" => Some(pb::KeepAwake::Off),
        "while_work_runs" => Some(pb::KeepAwake::WhileWorkRuns),
        "always" => Some(pb::KeepAwake::Always),
        _ => None,
    }
}

/// The settings of macOS that bring a Mac back (79.3), as read now.
struct Settings {
    login: AutoLogin,
    vault: FileVault,
    power: Option<Power>,
}

/// Loads "Keep awake" and starts the look at the machine, beside the
/// engine. Ends with the engine.
pub(crate) fn start(engine: &Engine) {
    tokio::spawn(watch(Arc::downgrade(&engine.inner)));
}

async fn watch(engine: Weak<Inner>) {
    if let Some(inner) = engine.upgrade() {
        (Engine { inner }).load_keep_awake().await;
    }
    let mut every = tokio::time::interval(KEEP_AWAKE_CHECK_EVERY);
    every.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    let mut sampled = tokio::time::Instant::now();
    loop {
        every.tick().await;
        let Some(inner) = engine.upgrade() else { return };
        let engine = Engine { inner };
        engine.apply_keep_awake().await;
        let registry = engine.registry().clone();
        if let Err(error) = crate::helpers::blocking(move || {
            registry.sample_foreground_commands();
            Ok(())
        })
        .await
        {
            tracing::warn!(%error, "terminal activity could not be sampled");
        }
        if sampled.elapsed() >= HOT_SAMPLE_EVERY {
            sampled = tokio::time::Instant::now();
            engine.sample_processes().await;
        }
    }
}

/// The processes of the machine now.
async fn processes(runner: &dyn MachineRunner) -> Result<Vec<Proc>, EngineError> {
    let program = if runner.os() == "macos" { "/bin/ps" } else { "ps" };
    let args = read::PS_ARGS.map(String::from);
    let ran = runner.run(program, &args).await?;
    if !ran.ok() {
        return Err(EngineError::internal(
            "ps",
            format!("status {:?}: {}", ran.code, last_line(&ran.stderr)),
        ));
    }
    Ok(read::processes(&ran.stdout))
}

fn last_line(text: &str) -> &str {
    text.lines().map(str::trim).rfind(|line| !line.is_empty()).unwrap_or("no text")
}

fn args(list: &[&str]) -> Vec<String> {
    list.iter().map(|arg| arg.to_string()).collect()
}

/// The boot time and the memory: `sysctl` on macOS, `/proc` on Linux. What
/// cannot be read is logged and left out.
async fn system(runner: &dyn MachineRunner) -> System {
    if runner.os() == "macos" {
        match runner.run(SYSCTL, &args(&read::SYSCTL_ARGS)).await {
            Ok(ran) => read::sysctl(&ran.stdout),
            Err(error) => {
                tracing::warn!(%error, "the boot time and the memory were not read");
                System::default()
            }
        }
    } else {
        match tokio::join!(runner.read("/proc/stat"), runner.read("/proc/meminfo")) {
            (Ok(stat), Ok(meminfo)) => read::linux(&stat.stdout, &meminfo.stdout),
            (Err(error), _) | (_, Err(error)) => {
                tracing::warn!(%error, "the boot time and the memory were not read");
                System::default()
            }
        }
    }
}

/// The settings of 79.3, read with no password.
async fn settings(runner: &dyn MachineRunner) -> Settings {
    let (login_args, vault_args, power_args) = (args(&LOGIN_ARGS), args(&["status"]), args(&["-g"]));
    let (login, vault, power) = tokio::join!(
        runner.run(DEFAULTS, &login_args),
        runner.run(FDESETUP, &vault_args),
        runner.run(PMSET, &power_args),
    );
    let login = match login {
        Ok(ran) => read::auto_login(ran.code, &ran.stdout, &ran.stderr),
        Err(error) => AutoLogin::Unknown(error.message),
    };
    let vault = match vault {
        Ok(ran) if ran.ok() => read::fdesetup(&ran.stdout),
        Ok(ran) => FileVault::Unknown(format!("fdesetup ended with status {:?}: {}", ran.code, last_line(&ran.stderr))),
        Err(error) => FileVault::Unknown(error.message),
    };
    let power = match power {
        Ok(ran) if ran.ok() => Some(read::pmset(&ran.stdout)),
        Ok(ran) => {
            tracing::warn!(code = ?ran.code, stderr = %last_line(&ran.stderr), "pmset did not answer");
            None
        }
        Err(error) => {
            tracing::warn!(%error, "pmset did not run");
            None
        }
    };
    Settings { login, vault, power }
}

/// The free and total bytes of the disk of `root`. `None`: not read.
async fn disk(root: PathBuf) -> Option<(u64, u64)> {
    match tokio::task::spawn_blocking(move || rustix::fs::statvfs(&root)).await {
        Ok(Ok(stat)) => Some((
            stat.f_bavail.saturating_mul(stat.f_frsize),
            stat.f_blocks.saturating_mul(stat.f_frsize),
        )),
        Ok(Err(error)) => {
            tracing::warn!(%error, "the free space of the disk was not read");
            None
        }
        Err(error) => {
            tracing::warn!(%error, "the read of the free space did not end");
            None
        }
    }
}

impl Engine {
    fn machine(&self) -> &Machine {
        &self.inner.machine
    }

    fn machine_runner(&self) -> Arc<dyn MachineRunner> {
        match self.machine().runner.lock() {
            Ok(runner) => runner.clone(),
            Err(poisoned) => poisoned.into_inner().clone(),
        }
    }

    /// A test's runner and waits in place of the machine's.
    #[cfg(test)]
    pub(crate) fn set_machine_runner(&self, runner: Arc<dyn MachineRunner>, waits: RestartWaits) {
        if let Ok(mut held) = self.machine().runner.lock() {
            *held = runner;
        }
        if let Ok(mut held) = self.machine().restart_waits.lock() {
            *held = waits;
        }
    }

    pub(crate) fn keep_awake(&self) -> pb::KeepAwake {
        self.machine()
            .keep_awake
            .lock()
            .map(|mode| *mode)
            .unwrap_or(pb::KeepAwake::WhileWorkRuns)
    }

    /// "Keep awake" of `state/machine.json`. No file, or a value that does
    /// not read: the default, and the log says why.
    async fn load_keep_awake(&self) {
        let _line = self.machine().file_line.lock().await;
        let file = self.paths().machine_file();
        let mode = match tokio::fs::read(&file).await {
            Ok(raw) => match serde_json::from_slice::<MachineFile>(&raw) {
                Ok(read) => read.keep_awake.as_deref().map(|name| {
                    mode_of(name).unwrap_or_else(|| {
                        tracing::warn!(%name, "state/machine.json has an unknown keep_awake: the default holds");
                        pb::KeepAwake::WhileWorkRuns
                    })
                }),
                Err(error) => {
                    tracing::warn!(%error, "state/machine.json is not JSON: the defaults hold");
                    None
                }
            },
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
            Err(error) => {
                tracing::warn!(%error, "state/machine.json cannot be read: the defaults hold");
                None
            }
        };
        if let (Some(mode), Ok(mut kept)) = (mode, self.machine().keep_awake.lock()) {
            *kept = mode;
        }
    }

    /// The turns that run now, in every workspace. An error when the
    /// workspaces cannot be read: a count then would be a guess.
    pub(crate) fn turns_running(&self) -> Result<usize, EngineError> {
        let workspaces = self.store(|s| s.workspaces())?;
        Ok(workspaces
            .iter()
            .map(|workspace| self.running_chats_of(&workspace.workspace_id).len())
            .sum())
    }

    /// Work runs: a chat runs a turn, or a terminal runs a command in the
    /// foreground (19.4).
    async fn work_runs(&self, runner: &dyn MachineRunner) -> bool {
        match self.turns_running() {
            Ok(0) => {}
            Ok(_) => return true,
            Err(error) => tracing::warn!(%error, "the workspaces were not read for Keep awake: no turn is counted"),
        }
        let shells: Vec<u32> = match self.store(|s| s.terminals()) {
            Ok(rows) => rows
                .into_iter()
                .filter(|row| row.running && row.pid != 0)
                .map(|row| row.pid)
                .collect(),
            Err(error) => {
                tracing::warn!(%error, "the terminals were not read for Keep awake");
                return false;
            }
        };
        if shells.is_empty() {
            return false;
        }
        match processes(runner).await {
            Ok(list) => list.iter().any(|process| shells.contains(&process.pid) && process.runs_a_command()),
            Err(error) => {
                tracing::warn!(%error, "the processes were not read for Keep awake");
                false
            }
        }
    }

    /// Holds the Mac awake, or lets it sleep, as "Keep awake" and the work
    /// say now. `caffeinate -i -w <engine>`; never `-d`.
    pub(crate) async fn apply_keep_awake(&self) {
        let _line = self.machine().awake_line.lock().await;
        let runner = self.machine_runner();
        if runner.os() != "macos" {
            return;
        }
        let want = match self.keep_awake() {
            pb::KeepAwake::Off => false,
            pb::KeepAwake::Always => true,
            pb::KeepAwake::WhileWorkRuns | pb::KeepAwake::Unspecified => self.work_runs(&*runner).await,
        };
        let mut hold = self.machine().live_hold();
        match (want, hold.is_some()) {
            (true, false) => match runner.hold_awake(std::process::id()) {
                Ok(held) => {
                    tracing::info!("this Mac is held awake: caffeinate -i runs");
                    *hold = Some(held);
                }
                Err(error) => tracing::warn!(%error, "this Mac could not be held awake"),
            },
            (false, true) => {
                tracing::info!("this Mac may sleep again: caffeinate stops");
                *hold = None;
            }
            _ => {}
        }
    }

    fn awake_held(&self) -> bool {
        self.machine().live_hold().is_some()
    }

    /// A sample of `ps` for the hot rule.
    async fn sample_processes(&self) {
        let _line = self.machine().sample_line.lock().await;
        let runner = self.machine_runner();
        match processes(&*runner).await {
            Ok(list) => {
                if let Ok(mut hot) = self.machine().hot.lock() {
                    hot.sample(now_ms(), &list);
                }
                let active = !crate::helpers::lock(&self.machine().load).samples.is_empty();
                if active && let Err(error) = self.record_load(&*runner, &list, now_ms()).await {
                    tracing::warn!(%error, "the machine load was not recorded");
                }
            }
            Err(error) => tracing::warn!(%error, "the processes were not sampled"),
        }
    }

    /// `set_keep_awake` (19.4): written to `state/machine.json`, then held or
    /// let go at once.
    pub(crate) async fn set_keep_awake(&self, set: pb::SetKeepAwake) -> Result<pb::MachineHealth, EngineError> {
        let mode = match pb::KeepAwake::try_from(set.keep_awake) {
            Ok(pb::KeepAwake::Unspecified) => pb::KeepAwake::WhileWorkRuns,
            Ok(mode) => mode,
            Err(_) => return Err(EngineError::invalid(format!("{} is not a value of keep_awake", set.keep_awake))),
        };
        let line = self.machine().file_line.lock().await;
        let file = self.paths().machine_file();
        let mut kept: MachineFile = match tokio::fs::read(&file).await {
            Ok(raw) => serde_json::from_slice(&raw).unwrap_or_else(|error| {
                tracing::warn!(%error, "state/machine.json was not JSON: it is written again");
                MachineFile::default()
            }),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => MachineFile::default(),
            Err(error) => return Err(EngineError::internal("reading state/machine.json", error)),
        };
        kept.keep_awake = Some(mode_name(mode).to_string());
        let text = serde_json::to_vec_pretty(&kept).map_err(|error| EngineError::internal("state/machine.json", error))?;
        let new = file.with_extension("json.new");
        tokio::fs::write(&new, text)
            .await
            .map_err(|error| EngineError::internal("writing state/machine.json", error))?;
        tokio::fs::rename(&new, &file)
            .await
            .map_err(|error| EngineError::internal("writing state/machine.json", error))?;
        if let Ok(mut held) = self.machine().keep_awake.lock() {
            *held = mode;
        }
        drop(line);
        tracing::info!(keep_awake = mode_name(mode), "Keep this Mac awake changed");
        self.apply_keep_awake().await;
        self.read_machine_health().await
    }

    /// `read_machine_health` (19.2, 19.3): the machine now. What cannot be
    /// read is left out or says so; it is never an error.
    pub(crate) async fn read_machine_health(&self) -> Result<pb::MachineHealth, EngineError> {
        let runner = self.machine_runner();
        let os = runner.os();
        let mac = os == "macos";
        let never_sampled = self.machine().hot.lock().map(|hot| hot.sampled_ms().is_none()).unwrap_or(true);
        let (system, settings, disk, ()) = tokio::join!(
            system(&*runner),
            async { if mac { Some(settings(&*runner).await) } else { None } },
            disk(self.paths().root().to_path_buf()),
            async {
                // The first sample now; then one each `HOT_SAMPLE_EVERY`.
                if never_sampled {
                    self.sample_processes().await;
                }
            },
        );
        let now = now_ms();
        let hot = self.machine().hot.lock().map(|hot| hot.hot(now)).unwrap_or_default();
        let mut lines: Vec<pb::HealthLine> = hot.iter().map(|hot| words::hot_line(hot, now)).collect();
        if let Some((free, _)) = disk {
            lines.extend(words::disk_line(free));
        }
        lines.extend(words::memory_line(system.pressure, system.memory_free_percent));
        let accounts = self.starts_since(system.boot_ms.unwrap_or(0));
        if let Some(newest) = accounts.iter().max_by_key(|start| start.started_ms) {
            lines.extend(words::start_line(newest, hot.first().map(|hot| hot.name.as_str())));
        }
        // Problems first, then warnings; each kind keeps its order.
        lines.sort_by_key(|line| std::cmp::Reverse(line.level));
        let mode = self.keep_awake();
        let held = self.awake_held();
        let (come_back, refused) = match &settings {
            Some(settings) => (
                vec![
                    words::auto_login_row(&settings.login, &settings.vault),
                    words::filevault_row(&settings.vault),
                    words::power_row(settings.power.as_ref()),
                    words::sleep_row(settings.power.as_ref(), mode, held),
                ],
                words::restart_refusal(os, &settings.login, &settings.vault),
            ),
            None => (Vec::new(), words::restart_refusal(os, &AutoLogin::Off, &FileVault::Off)),
        };
        let (restart_refused, restart_fix) = refused.unwrap_or_default();
        Ok(pb::MachineHealth {
            os: os.to_string(),
            now_ms: now,
            boot_ms: system.boot_ms.unwrap_or(0),
            disk_free_bytes: disk.map(|(free, _)| free).unwrap_or(0),
            disk_total_bytes: disk.map(|(_, total)| total).unwrap_or(0),
            memory_free_percent: system.memory_free_percent,
            lines,
            accounts,
            come_back,
            keep_awake: mode as i32,
            awake_held: held,
            restart: Some(restart::state_of(&self.machine().restart)),
            restart_refused,
            restart_fix,
        })
    }

    /// The newest start of each account of each agent since `boot_ms`, by
    /// agent then account.
    fn starts_since(&self, boot_ms: u64) -> Vec<pb::AccountStart> {
        let rows = match self.store(|s| s.chat_starts("", HEALTH_STARTS_READ)) {
            Ok(rows) => rows,
            Err(error) => {
                tracing::warn!(%error, "the starts were not read for the health");
                return Vec::new();
            }
        };
        let mut newest: Vec<pb::AccountStart> = Vec::new();
        for row in rows.into_iter().filter(|row| row.started_ms >= boot_ms) {
            if newest.iter().any(|start| start.agent == row.agent && start.account == row.account) {
                continue;
            }
            newest.push(pb::AccountStart {
                agent: row.agent,
                account: row.account,
                outcome: row.outcome,
                total_ms: row.total_ms,
                started_ms: row.started_ms,
            });
        }
        newest.sort_by(|a, b| a.agent.cmp(&b.agent).then_with(|| a.account.cmp(&b.account)));
        newest
    }

    /// `restart_machine` (19.5): refused with the reason and the fix when
    /// this Mac would not come back by itself; else marked, and carried
    /// beside the command. A restart that waits or was sent is the answer
    /// again.
    pub(crate) async fn restart_machine(&self, ask: pb::RestartMachine) -> Result<pb::MachineRestart, EngineError> {
        let runner = self.machine_runner();
        let state = restart::state_of(&self.machine().restart).state();
        if !matches!(state, pb::RestartState::Waiting | pb::RestartState::Sent) {
            let read = if runner.os() == "macos" {
                Some(settings(&*runner).await)
            } else {
                None
            };
            let refused = match &read {
                Some(read) => words::restart_refusal(runner.os(), &read.login, &read.vault),
                None => words::restart_refusal(runner.os(), &AutoLogin::Off, &FileVault::Off),
            };
            if let Some((why, fix)) = refused {
                return Err(EngineError::new(pb::ErrorCode::FailedPrecondition, format!("{why} {fix}")));
            }
        }
        if let Some(generation) = restart::begin(&self.machine().restart, ask.now) {
            tracing::warn!(now = ask.now, "the owner asked to restart this Mac");
            let engine = self.clone();
            let waits = self.machine().restart_waits.lock().map(|waits| *waits).unwrap_or_default();
            // A new restart answers `WAITING` (19.5). Read before the task
            // starts: with no turn running it can send the restart first.
            let asked = restart::state_of(&self.machine().restart);
            tokio::spawn(restart::run(
                self.machine().restart.clone(),
                generation,
                runner,
                move || engine.turns_running(),
                waits,
            ));
            return Ok(asked);
        }
        Ok(restart::state_of(&self.machine().restart))
    }

    /// `cancel_restart` (19.5).
    pub(crate) fn cancel_restart(&self) -> pb::MachineRestart {
        restart::cancel(&self.machine().restart);
        restart::state_of(&self.machine().restart)
    }
}

#[cfg(test)]
mod tests {
    use std::path::Path;
    use std::time::Duration;

    use bastion_core::Paths;
    use bastion_net::devices::CLI_DEVICE_ID;
    use bastion_protocol::pb::command::Body;
    use bastion_protocol::pb::command_result::Result as Outcome;
    use bastion_store::{ChatStartRow, SharedStore, Store, TerminalRow};
    use bastion_term::registry::{Caller, Registry, RegistryOptions, Upper};

    use super::runner::fake::FakeRunner;
    use super::*;
    use crate::engine::EngineOptions;

    #[tokio::test]
    async fn e4194_health_reaps_an_expired_hold_once_without_restarting_it() -> Result<(), Box<dyn std::error::Error>> {
        use std::sync::atomic::{AtomicBool, Ordering};
        struct Hold(Arc<AtomicBool>);
        impl AwakeHold for Hold {
            fn alive(&mut self) -> bool {
                self.0.load(Ordering::SeqCst)
            }
        }

        let dir = tempfile::tempdir()?;
        let engine = engine(dir.path()).await;
        let runner = charlot(true);
        engine.set_machine_runner(runner.clone(), short());
        let _line = engine.machine().awake_line.lock().await;
        *crate::helpers::lock(&engine.machine().keep_awake) = pb::KeepAwake::Always;
        let alive = Arc::new(AtomicBool::new(true));
        *crate::helpers::lock(&engine.machine().hold) = Some(Box::new(Hold(alive.clone())));

        for live in [true, false, false] {
            alive.store(live, Ordering::SeqCst);
            let health = engine.read_machine_health().await?;
            assert_eq!(health.awake_held, live);
            assert_eq!(health.keep_awake(), pb::KeepAwake::Always);
            let row = health.come_back.iter().find(|row| row.id == "sleep");
            assert_eq!(row.map(|row| row.value.contains("holding now")), Some(live));
            assert_eq!(Arc::strong_count(&alive), if live { 2 } else { 1 });
        }
        assert!(!runner.log().iter().any(|line| line.starts_with("hold")));
        Ok(())
    }

    /// fseventsd at 99% of one CPU all its 130 days; a shell that waits.
    const PS_IDLE: &str = "  343   343    0     0 185328:00.00 130-00:00:00 /System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/FSEvents.framework/Versions/A/Support/fseventsd
 1313  1313 1313   501   0:00.30       02:09 /bin/zsh
";

    async fn engine(dir: &Path) -> Engine {
        let paths = Paths::new(dir.join("root"));
        std::fs::create_dir_all(dir.join("root/state")).expect("state");
        let store: SharedStore = Arc::new(Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = Registry::load(options).await.expect("the registry");
        Engine::start(EngineOptions {
            paths,
            store,
            registry,
            tools: Err(EngineError::not_found("no tools in this test")),
            home: dir.join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine")
    }

    /// The MacBook of 22 Nov: 130 days up, fseventsd stuck, no automatic
    /// login, FileVault off, no `autorestart`.
    fn charlot(login: bool) -> Arc<FakeRunner> {
        let runner = FakeRunner::mac();
        let boot_s = (now_ms() - 130 * 86_400_000) / 1_000;
        runner.said(
            SYSCTL,
            0,
            &format!("{{ sec = {boot_s}, usec = 0 }} Sun Jul 15 10:00:00 2026\n61\n1\n"),
            "",
        );
        if login {
            runner.said(DEFAULTS, 0, "marc\n", "");
        } else {
            runner.said(
                DEFAULTS,
                1,
                "",
                "The domain/default pair of (/Library/Preferences/com.apple.loginwindow, autoLoginUser) does not exist\n",
            );
        }
        runner.said(FDESETUP, 0, "FileVault is Off.\n", "");
        runner.said(PMSET, 0, " sleep 0 (sleep prevented by caffeinate)\n displaysleep 10\n", "");
        runner.said("/bin/ps", 0, PS_IDLE, "");
        runner.said(restart::OSASCRIPT, 0, "", "");
        Arc::new(runner)
    }

    fn short() -> RestartWaits {
        RestartWaits {
            turn_wait: Duration::from_millis(300),
            turn_step: Duration::from_millis(20),
            stall: Duration::from_secs(60),
        }
    }

    async fn command(engine: &Engine, device: &str, body: Body) -> Outcome {
        let caller = Caller {
            device_id: device.to_string(),
            local: true,
            connection: 1,
            peer_pid: None,
        };
        let command = pb::Command {
            command_id: bastion_protocol::ids::new_id(),
            body: Some(body),
        };
        Upper::execute_from(engine, command, &caller).await.result.expect("a result")
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1903_health_of_charlot_names_fseventsd_the_settings_and_refuses_the_restart() {
        let dir = tempfile::tempdir().expect("temp dir");
        let engine = engine(dir.path()).await;
        let runner = charlot(false);
        engine.set_machine_runner(runner.clone(), short());
        // A slow start of account b since the boot.
        let start = ChatStartRow {
            start_id: bastion_protocol::ids::new_id(),
            chat_id: "c1".to_string(),
            workspace_id: "w1".to_string(),
            agent: "claude".to_string(),
            account: "b".to_string(),
            started_ms: now_ms() - 60_000,
            total_ms: 41_000,
            outcome: "ok".to_string(),
            ..Default::default()
        };
        engine.store(|s| s.insert_chat_start(&start)).expect("a start");
        let Outcome::MachineHealth(health) = command(&engine, "app", Body::ReadMachineHealth(pb::ReadMachineHealth {})).await else {
            panic!("no health");
        };
        assert_eq!(health.os, "macos");
        assert!(health.now_ms - health.boot_ms >= 130 * 86_400_000 - 1_000);
        assert_eq!(health.memory_free_percent, Some(61));
        assert!(health.disk_total_bytes > 0);
        // The disk of the Mac that runs the test can add its own line: each line is found by its kind.
        let line = |kind: &str| {
            health
                .lines
                .iter()
                .find(|line| line.kind == kind)
                .map(|line| (line.text.as_str(), line.fix.as_str()))
        };
        assert_eq!(
            line("hot_process"),
            Some(("fseventsd has used all of one CPU for 18 weeks.", "Restart this Mac."))
        );
        assert_eq!(
            line("agent_start"),
            Some((
                "Claude starts in 41 s on account b, near the 60 s limit.",
                "Restart this Mac: every start waits for fseventsd."
            ))
        );
        assert_eq!(health.lines[0].kind, "hot_process", "a problem comes first");
        assert_eq!(health.accounts.len(), 1);
        let ids: Vec<&str> = health.come_back.iter().map(|row| row.id.as_str()).collect();
        assert_eq!(ids, ["auto_login", "filevault", "power_restart", "sleep"]);
        assert_eq!(health.come_back[0].state, pb::ComeBackState::Off as i32);
        assert_eq!(health.come_back[2].value, "Not offered on a MacBook");
        assert!(health.restart_refused.starts_with("This Mac does not log in by itself"));
        // The command refuses too, with the reason and the fix, and asks nothing of macOS.
        let Outcome::Error(error) = command(&engine, "app", Body::RestartMachine(pb::RestartMachine { now: true })).await else {
            panic!("a restart with no automatic login");
        };
        assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
        assert!(
            error.message.contains("login window") && error.message.contains("Automatically log in as"),
            "{}",
            error.message
        );
        assert!(!runner.log().iter().any(|run| run.starts_with("osascript")));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1903_restart_with_automatic_login_waits_then_asks_and_cli_is_refused() {
        let dir = tempfile::tempdir().expect("temp dir");
        let engine = engine(dir.path()).await;
        let runner = charlot(true);
        engine.set_machine_runner(runner.clone(), short());
        let Outcome::Error(refused) = command(&engine, CLI_DEVICE_ID, Body::RestartMachine(pb::RestartMachine { now: false })).await else {
            panic!("an agent restarts the Mac");
        };
        assert_eq!(refused.message, "Use the app.");
        let Outcome::MachineRestart(restart) = command(&engine, "app", Body::RestartMachine(pb::RestartMachine { now: false })).await
        else {
            panic!("no restart");
        };
        assert_eq!(restart.state(), pb::RestartState::Waiting);
        // Long enough for a loaded test run; it ends as soon as the restart is sent.
        for _ in 0..3_000 {
            if restart::state_of(&engine.machine().restart).state() == pb::RestartState::Sent {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert_eq!(
            restart::state_of(&engine.machine().restart).state(),
            pb::RestartState::Sent,
            "no turn runs: it goes at once"
        );
        assert_eq!(runner.log().iter().filter(|run| run.starts_with("osascript")).count(), 1);
        let Outcome::MachineRestart(again) = command(&engine, "phone", Body::CancelRestart(pb::CancelRestart {})).await else {
            panic!("no answer to cancel");
        };
        assert_eq!(again.state(), pb::RestartState::Sent, "a sent restart cannot be stopped");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1903_keep_awake_holds_caffeinate_while_a_terminal_runs_a_command_and_is_kept() {
        let dir = tempfile::tempdir().expect("temp dir");
        let engine = engine(dir.path()).await;
        let runner = charlot(true);
        engine.set_machine_runner(runner.clone(), short());
        // The default: while work runs. Nothing runs.
        engine.apply_keep_awake().await;
        assert!(!engine.awake_held());
        // A terminal whose shell runs a command in the foreground.
        let row = TerminalRow {
            terminal_id: bastion_protocol::ids::new_id(),
            workspace_id: String::new(),
            name: String::new(),
            folder: String::new(),
            folder_private: false,
            git_login_id: String::new(),
            cols: 80,
            rows: 24,
            created_ms: now_ms(),
            restarts: 0,
            running: true,
            pid: 1313,
            pid_start: 0,
        };
        engine.store(|s| s.put_terminal(&row)).expect("a terminal");
        runner.said("/bin/ps", 0, &PS_IDLE.replace("1313  1313 1313", "1313  1313 1400"), "");
        engine.apply_keep_awake().await;
        assert!(engine.awake_held());
        let pid = std::process::id();
        assert_eq!(
            runner.log().iter().filter(|run| run.starts_with("hold")).collect::<Vec<_>>(),
            [&format!("hold caffeinate -i -w {pid}")]
        );
        // The command ends: caffeinate stops.
        runner.said("/bin/ps", 0, PS_IDLE, "");
        engine.apply_keep_awake().await;
        assert!(!engine.awake_held());
        // The engine's own keep-awake loop may run `ps` after this on a busy
        // Mac: the last thing done to caffeinate counts, not the last run.
        assert_eq!(
            runner.log().iter().rfind(|run| run.contains("caffeinate")).map(String::as_str),
            Some("stop caffeinate")
        );
        // Always: held with nothing running, written to state/machine.json, and read again at a start.
        let Outcome::MachineHealth(health) = command(
            &engine,
            "app",
            Body::SetKeepAwake(pb::SetKeepAwake {
                keep_awake: pb::KeepAwake::Always as i32,
            }),
        )
        .await
        else {
            panic!("no health");
        };
        assert_eq!((health.keep_awake, health.awake_held), (pb::KeepAwake::Always as i32, true));
        assert_eq!(health.come_back[3].value, "Kept awake by Bastion all the time, holding now");
        let file = std::fs::read_to_string(engine.paths().machine_file()).expect("the file");
        assert!(file.contains("\"always\""), "{file}");
        // Off: stopped at once.
        command(
            &engine,
            "app",
            Body::SetKeepAwake(pb::SetKeepAwake {
                keep_awake: pb::KeepAwake::Off as i32,
            }),
        )
        .await;
        assert!(!engine.awake_held());
        // `cli` may not change it; a value of no meaning is refused.
        let Outcome::Error(cli) = command(&engine, CLI_DEVICE_ID, Body::SetKeepAwake(pb::SetKeepAwake { keep_awake: 3 })).await else {
            panic!("cli changed it");
        };
        assert_eq!(cli.message, "Use the app.");
        let Outcome::Error(bad) = command(&engine, "app", Body::SetKeepAwake(pb::SetKeepAwake { keep_awake: 9 })).await else {
            panic!("a value of no meaning");
        };
        assert_eq!(bad.code, pb::ErrorCode::InvalidArgument as i32);
        let other = Engine {
            inner: engine.inner.clone(),
        };
        if let Ok(mut mode) = other.machine().keep_awake.lock() {
            *mode = pb::KeepAwake::Always;
        }
        other.load_keep_awake().await;
        assert_eq!(other.keep_awake(), pb::KeepAwake::Off, "read back from the file");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1903_linux_has_no_come_back_settings_no_hold_and_no_restart() {
        let dir = tempfile::tempdir().expect("temp dir");
        let engine = engine(dir.path()).await;
        let runner = FakeRunner {
            os: "linux",
            ..Default::default()
        };
        runner.said("/proc/stat", 0, "btime 1795346923\n", "");
        runner.said("/proc/meminfo", 0, "MemTotal: 100 kB\nMemAvailable: 40 kB\n", "");
        runner.said("ps", 0, "", "");
        let runner = Arc::new(runner);
        engine.set_machine_runner(runner.clone(), short());
        let health = engine.read_machine_health().await.expect("health");
        assert_eq!((health.boot_ms, health.memory_free_percent), (1_795_346_923_000, Some(40)));
        assert!(health.come_back.is_empty());
        assert_eq!(health.restart_refused, "Bastion restarts a Mac only.");
        if let Ok(mut mode) = engine.machine().keep_awake.lock() {
            *mode = pb::KeepAwake::Always;
        }
        engine.apply_keep_awake().await;
        assert!(!engine.awake_held(), "no caffeinate on Linux");
        assert!(engine.restart_machine(pb::RestartMachine { now: true }).await.is_err());
    }

    /// Part 21: the access list through the command, on Linux (folders
    /// only) and on a Mac with no TCC.db (Full Disk Access not known); an
    /// agent never reads it.
    #[tokio::test(flavor = "multi_thread")]
    async fn e2101_read_access_names_the_folders_and_refuses_cli() {
        let dir = tempfile::tempdir().expect("temp dir");
        let engine = engine(dir.path()).await;
        std::fs::create_dir_all(dir.path().join("home/.claude")).expect("claude");
        std::fs::create_dir_all(dir.path().join("home/Code")).expect("code");
        let linux = FakeRunner {
            os: "linux",
            ..Default::default()
        };
        engine.set_machine_runner(Arc::new(linux), short());
        let Outcome::Access(access) = command(&engine, "app", Body::ReadAccess(pb::ReadAccess {})).await else {
            panic!("no access list");
        };
        assert_eq!(access.os, "linux");
        let ids: Vec<&str> = access.groups.iter().map(|group| group.id.as_str()).collect();
        assert_eq!(ids, ["folders"]);
        let folders = &access.groups[0];
        let titles: Vec<&str> = folders.rows.iter().map(|row| row.title.as_str()).collect();
        assert_eq!(titles, ["Bastion's folder", "Projects folder", "Claude"]);
        assert_eq!(folders.rows[0].path, dir.path().join("root").display().to_string());
        assert!(!folders.note.contains("macOS"), "{}", folders.note);

        engine.set_machine_runner(Arc::new(FakeRunner::mac()), short());
        let Outcome::Access(mac) = command(&engine, "app", Body::ReadAccess(pb::ReadAccess {})).await else {
            panic!("no access list");
        };
        let ids: Vec<&str> = mac.groups.iter().map(|group| group.id.as_str()).collect();
        assert_eq!(ids, ["permissions", "folders"], "no launchd folder: no jobs");
        assert_eq!(mac.groups[0].rows[0].state, "Not known");

        let Outcome::Error(refused) = command(&engine, CLI_DEVICE_ID, Body::ReadAccess(pb::ReadAccess {})).await else {
            panic!("an agent read the access list");
        };
        assert_eq!(refused.message, "Use the app.");
    }

    #[tokio::test]
    async fn e3707_facts_do_not_start_history_and_a_cli_cannot_read_them() -> Result<(), std::io::Error> {
        let dir = tempfile::tempdir()?;
        let engine = engine(dir.path()).await;
        let runner = charlot(false);
        runner.said(PMSET, 0, "Now drawing from 'AC Power'", "");
        engine.set_machine_runner(runner.clone(), short());
        let read = || Body::ReadMachineFacts(pb::ReadMachineFacts {});
        let Outcome::Error(error) = command(&engine, CLI_DEVICE_ID, read()).await else {
            panic!("a CLI could read Mac details");
        };
        assert_eq!(error.message, "Use the app.");
        assert!(!runner.log().iter().any(|line| line.ends_with("-g batt")));
        let Outcome::MachineFacts(report) = command(&engine, "phone", read()).await else {
            panic!("the phone did not get a reply");
        };
        assert_eq!(report.on_battery, Some(false));
        assert!(report.battery_percent.is_none());
        assert_eq!(runner.log().iter().filter(|line| line.ends_with("-g batt")).count(), 1);
        assert!(crate::helpers::lock(&engine.machine().load).samples.is_empty());
        Ok(())
    }

    #[tokio::test]
    async fn e3693_load_is_opt_in_cli_refused_and_parallel_first_reads_do_not_sample_twice() -> Result<(), std::io::Error> {
        let dir = tempfile::tempdir()?;
        let engine = engine(dir.path()).await;
        let runner = charlot(false);
        engine.set_machine_runner(runner.clone(), short());
        let read = || Body::ReadMachineLoad(pb::ReadMachineLoad {});
        let Outcome::Error(refused) = command(&engine, CLI_DEVICE_ID, read()).await else {
            panic!("a CLI could start measurement");
        };
        assert_eq!(refused.message, "Use the app.");
        assert!(crate::helpers::lock(&engine.machine().load).samples.is_empty());
        let reads = || runner.log().iter().filter(|line| line.starts_with("sysctl ")).count();
        let initial = reads();
        engine.sample_processes().await;
        assert_eq!(reads(), initial);
        assert!(crate::helpers::lock(&engine.machine().load).samples.is_empty());
        let (one, two) = tokio::join!(command(&engine, "app", read()), command(&engine, "phone", read()));
        let (Outcome::MachineLoad(one), Outcome::MachineLoad(two)) = (one, two) else {
            panic!("load not returned to both clients");
        };
        assert_eq!(one.samples.len(), 1);
        assert_eq!(one.samples, two.samples);
        let sample = one.samples[0];
        assert!(sample.at_ms <= one.measured_ms);
        assert_eq!(sample.processes, 2);
        assert_eq!(sample.agents, Some(0));
        assert_eq!(sample.memory_percent, Some(39));
        assert_eq!(sample.processor_percent, None);
        engine.sample_processes().await;
        assert_eq!(reads(), initial + 1);
        assert!(!format!("{one:?}").contains("fseventsd"));
        Ok(())
    }

    #[tokio::test]
    async fn e3693_a_broken_process_scan_never_reports_zero_or_activates_sampling() -> Result<(), std::io::Error> {
        let dir = tempfile::tempdir()?;
        let engine = engine(dir.path()).await;
        let runner = charlot(false);
        runner.said("/bin/ps", 0, "not a process", "");
        engine.set_machine_runner(runner.clone(), short());
        assert!(engine.read_machine_load().await.is_err());
        assert!(crate::helpers::lock(&engine.machine().load).samples.is_empty());
        runner.said("/bin/ps", 0, PS_IDLE, "");
        runner.said(SYSCTL, 0, "unknown", "");
        let Ok(report) = engine.read_machine_load().await else {
            panic!("no reading")
        };
        assert_eq!(report.samples[0].memory_percent, None);
        Ok(())
    }
}
