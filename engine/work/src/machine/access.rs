//! Part 21 (CONTRACTS-8.md section 21). What Bastion can reach on the
//! engine's machine, read when asked: the permissions macOS gave the engine
//! and the app (TCC.db), the jobs of Bastion that launchd starts, and the
//! folders Bastion uses. Every chat and terminal is a child of the engine,
//! so macOS gives them the engine's permissions.
//!
//! macOS lets a program read TCC.db only with Full Disk Access: that open
//! is also the test of Full Disk Access. Nothing here asks macOS for a
//! permission, so no read shows a prompt.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_protocol::pb;
use rusqlite::{Connection, OpenFlags};

use super::runner::MachineRunner;
use super::words::agent_name;
use crate::chats::accounts::account_folder;
use crate::engine::Engine;

pub(crate) const PLUTIL: &str = "/usr/bin/plutil";
pub(crate) const LAUNCHCTL: &str = "/bin/launchctl";
pub(crate) const MDFIND: &str = "/usr/bin/mdfind";

/// The TCC.db of the whole Mac: Full Disk Access, Accessibility, screen
/// recording. The user's own is in the home folder (`user_tcc`).
pub(crate) const SYSTEM_TCC: &str = "/Library/Application Support/com.apple.TCC/TCC.db";

/// The Mac app as TCC.db names it.
pub(crate) const APP_ID: &str = "com.marclamy.bastion.mac";

/// The jobs of Bastion in the user's launchd folder: `com.marclamy.bastion.*.plist`.
const JOB_PREFIX: &str = "com.marclamy.bastion.";

const PRIVACY_PAGE: &str = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension";
const LOGIN_ITEMS_PAGE: &str = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension";

const FULL_DISK: &str = "kTCCServiceSystemPolicyAllFiles";
const AUTOMATION: &str = "kTCCServiceAppleEvents";

/// The permissions of macOS in the order of the list: its name, and what it
/// lets a program do. A permission not in the table comes last, by the name
/// macOS gives it.
const SERVICES: [(&str, &str, &str); 23] = [
    (
        FULL_DISK,
        "Full Disk Access",
        "open every file of the Mac, Mail, Messages and the data of other apps included",
    ),
    (
        "kTCCServiceSystemPolicyDesktopFolder",
        "Desktop folder",
        "open the files in Desktop",
    ),
    (
        "kTCCServiceSystemPolicyDocumentsFolder",
        "Documents folder",
        "open the files in Documents",
    ),
    (
        "kTCCServiceSystemPolicyDownloadsFolder",
        "Downloads folder",
        "open the files in Downloads",
    ),
    (
        "kTCCServiceFileProviderDomain",
        "iCloud Drive and cloud folders",
        "open the files of iCloud Drive and other cloud folders",
    ),
    (
        "kTCCServiceSystemPolicyNetworkVolumes",
        "Network volumes",
        "open the files of servers mounted on the Mac",
    ),
    (
        "kTCCServiceSystemPolicyRemovableVolumes",
        "Removable volumes",
        "open the files of USB drives and memory cards",
    ),
    (
        "kTCCServiceSystemPolicyAppData",
        "Data of other apps",
        "read the data that other apps keep",
    ),
    ("kTCCServiceSystemPolicyAppBundles", "App Management", "update or delete other apps"),
    (
        "kTCCServiceAccessibility",
        "Accessibility",
        "read and control the windows of other apps",
    ),
    ("kTCCServicePostEvent", "Keyboard and mouse", "send keys and clicks to other apps"),
    (
        "kTCCServiceListenEvent",
        "Input Monitoring",
        "read the keys you press in other apps",
    ),
    (
        "kTCCServiceScreenCapture",
        "Screen recording",
        "see the screen and hear the sound of the Mac",
    ),
    (AUTOMATION, "Automation", "control another app"),
    ("kTCCServiceMicrophone", "Microphone", "hear the microphone"),
    ("kTCCServiceCamera", "Camera", "see through the camera"),
    ("kTCCServiceAddressBook", "Contacts", "read your contacts"),
    ("kTCCServiceCalendar", "Calendars", "read your calendars"),
    ("kTCCServiceReminders", "Reminders", "read your reminders"),
    ("kTCCServicePhotos", "Photos", "read your photos"),
    (
        "kTCCServiceDeveloperTool",
        "Developer Tools",
        "run programs that macOS does not check first",
    ),
    ("kTCCServiceBluetoothAlways", "Bluetooth", "use Bluetooth"),
    (
        "kTCCServiceSpeechRecognition",
        "Speech recognition",
        "send speech to Apple to be written down",
    ),
];

/// The user's TCC.db: the folders, the microphone, Automation.
pub(crate) fn user_tcc(home: &Path) -> PathBuf {
    home.join("Library/Application Support/com.apple.TCC/TCC.db")
}

/// One row of a TCC.db for the engine or the app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct TccRow {
    pub service: String,
    pub client: String,
    /// The app that Automation controls; "UNUSED" for the others.
    pub target: String,
    /// 0 denied, 1 not decided, 2 allowed, 3 limited.
    pub auth: i64,
    /// Seconds since the Unix epoch.
    pub modified_s: i64,
}

/// What macOS says of the engine and the app.
#[derive(Debug, Default)]
pub(crate) struct Tcc {
    /// The user's TCC.db opens. `None`: macOS did not say (no such file).
    pub full_disk: Option<bool>,
    /// The rows of both TCC.db for `clients`. `None`: macOS keeps them from
    /// the engine.
    pub rows: Option<Vec<TccRow>>,
    /// The names of the apps that Automation controls, by bundle ID.
    pub names: HashMap<String, String>,
}

/// Reads both TCC.db for `clients` (blocking). A TCC.db that cannot be read
/// is logged with its cause and left out.
pub(crate) fn read_tcc(user_db: &Path, system_db: &Path, clients: &[String]) -> Tcc {
    let full_disk = match std::fs::File::open(user_db) {
        Ok(_) => Some(true),
        Err(error) if error.kind() == std::io::ErrorKind::PermissionDenied => Some(false),
        Err(error) => {
            tracing::warn!(%error, "the user's TCC.db did not open");
            None
        }
    };
    if full_disk != Some(true) {
        return Tcc {
            full_disk,
            ..Tcc::default()
        };
    }
    let mut rows = Vec::new();
    for db in [user_db, system_db] {
        match tcc_rows(db) {
            Ok(found) => rows.extend(found.into_iter().filter(|row| clients.contains(&row.client))),
            Err(error) => tracing::warn!(%error, db = %db.display(), "a TCC.db could not be read"),
        }
    }
    Tcc {
        full_disk,
        rows: Some(rows),
        names: HashMap::new(),
    }
}

/// The name of each app that Automation controls ("System Events" for
/// `com.apple.systemevents`), from Spotlight. One that Spotlight does not
/// find keeps its bundle ID.
pub(crate) async fn name_targets(runner: &dyn MachineRunner, tcc: &mut Tcc) {
    let mut targets: Vec<String> = tcc
        .rows
        .iter()
        .flatten()
        .filter(|row| row.service == AUTOMATION)
        .map(|row| row.target.clone())
        .collect();
    targets.sort();
    targets.dedup();
    for target in targets {
        // A bundle ID is letters, digits, dots and dashes: nothing to quote.
        if !target.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-') {
            continue;
        }
        let query = format!("kMDItemCFBundleIdentifier == '{target}'");
        match runner.run(MDFIND, &[query]).await {
            Ok(ran) if ran.ok() => {
                let name = ran
                    .stdout
                    .lines()
                    .find_map(|line| Path::new(line.trim()).file_stem()?.to_str().map(str::to_string));
                if let Some(name) = name {
                    tcc.names.insert(target, name);
                }
            }
            Ok(ran) => tracing::warn!(code = ?ran.code, stderr = %ran.stderr.trim(), "mdfind failed"),
            Err(error) => tracing::warn!(%error, "mdfind did not run"),
        }
    }
}

fn tcc_rows(db: &Path) -> rusqlite::Result<Vec<TccRow>> {
    let connection = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX)?;
    let mut statement = connection.prepare("SELECT service, client, indirect_object_identifier, auth_value, last_modified FROM access")?;
    let rows = statement.query_map([], |row| {
        Ok(TccRow {
            service: row.get(0)?,
            client: row.get(1)?,
            target: row.get(2)?,
            auth: row.get(3)?,
            modified_s: row.get(4)?,
        })
    })?;
    rows.collect()
}

fn service_index(service: &str) -> usize {
    SERVICES.iter().position(|(id, _, _)| *id == service).unwrap_or(SERVICES.len())
}

/// "Allowed", and whether it is on, for an `auth_value` of TCC.db.
fn auth_state(auth: i64) -> (&'static str, bool) {
    match auth {
        2 => ("Allowed", true),
        3 => ("Limited", true),
        0 => ("Not allowed", false),
        1 => ("Not decided", false),
        _ => ("Not known", false),
    }
}

/// The group "macOS permissions" (21.2): Full Disk Access first, from the
/// open of TCC.db, then each row of TCC.db in the order of `SERVICES`, the
/// engine's before the app's.
pub(crate) fn permissions_group(tcc: &Tcc) -> pb::AccessGroup {
    const ENGINE: &str = "The engine, its chats and its terminals";
    const APP: &str = "The Bastion app";
    let rows = tcc.rows.as_deref().unwrap_or_default();
    let is_app = |row: &TccRow| row.client == APP_ID;
    let full_disk_changed = rows
        .iter()
        .find(|row| row.service == FULL_DISK && !is_app(row))
        .map_or(0, |row| ms(row.modified_s));
    let (state, on, detail) = match tcc.full_disk {
        Some(true) => ("Allowed", true, format!("{ENGINE} can {}.", SERVICES[0].2)),
        Some(false) => (
            "Not allowed",
            false,
            format!("{ENGINE} open only the files that macOS does not guard, and the folders you allowed."),
        ),
        None => ("Not known", false, "macOS did not say.".to_string()),
    };
    let mut list = vec![pb::AccessRow {
        key: "full_disk".to_string(),
        title: SERVICES[0].1.to_string(),
        detail,
        state: state.to_string(),
        on,
        path: String::new(),
        changed_ms: full_disk_changed,
    }];
    let mut others: Vec<&TccRow> = rows.iter().filter(|row| row.service != FULL_DISK || is_app(row)).collect();
    others.sort_by(|a, b| {
        (service_index(&a.service), &a.service, is_app(a), &a.target).cmp(&(service_index(&b.service), &b.service, is_app(b), &b.target))
    });
    list.extend(others.into_iter().map(|row| {
        let (state, on) = auth_state(row.auth);
        let who = if is_app(row) { APP } else { ENGINE };
        let short = row.service.trim_start_matches("kTCCService");
        let (mut title, verb) = match SERVICES.iter().find(|(id, _, _)| *id == row.service) {
            Some(_) if row.service == AUTOMATION => {
                let app = tcc.names.get(&row.target).unwrap_or(&row.target);
                (format!("Automation of {app}"), format!("control {app}"))
            }
            Some((_, title, verb)) => (title.to_string(), verb.to_string()),
            None => (short.to_string(), format!("use what macOS calls {short}")),
        };
        if is_app(row) {
            title.push_str(" (Bastion app)");
        }
        let detail = if on {
            format!("{who} can {verb}.")
        } else {
            format!("{who} may not {verb}.")
        };
        pb::AccessRow {
            key: format!("{}/{}/{}", row.service, if is_app(row) { "app" } else { "engine" }, row.target),
            title,
            detail,
            state: state.to_string(),
            on,
            path: String::new(),
            changed_ms: ms(row.modified_s),
        }
    }));
    let note = if tcc.rows.is_some() {
        "What macOS lets Bastion do. Each chat and terminal has the engine's rights. Change them in System Settings → Privacy & Security."
    } else {
        "What macOS lets Bastion do. Without Full Disk Access, macOS keeps the rest of this list from Bastion: see it in System Settings → Privacy & Security."
    };
    pb::AccessGroup {
        id: "permissions".to_string(),
        title: "macOS permissions".to_string(),
        note: note.to_string(),
        settings_url: PRIVACY_PAGE.to_string(),
        rows: list,
    }
}

fn ms(seconds: i64) -> u64 {
    u64::try_from(seconds).unwrap_or(0).saturating_mul(1_000)
}

/// The group "Starts by itself" (21.2): each `com.marclamy.bastion.*.plist` of the
/// user's launchd folder, what it runs and when, and whether it runs now.
/// `None` when there is none.
pub(crate) async fn jobs_group(runner: &dyn MachineRunner, home: &Path) -> Option<pb::AccessGroup> {
    let folder = home.join("Library/LaunchAgents");
    let files = crate::helpers::blocking(move || {
        let mut files: Vec<PathBuf> = match std::fs::read_dir(&folder) {
            Ok(entries) => entries
                .filter_map(|entry| entry.ok().map(|entry| entry.path()))
                .filter(|path| {
                    path.file_name()
                        .and_then(|name| name.to_str())
                        .is_some_and(|name| name.starts_with(JOB_PREFIX) && name.ends_with(".plist"))
                })
                .collect(),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Vec::new(),
            Err(error) => {
                tracing::warn!(%error, "the launchd folder could not be listed");
                Vec::new()
            }
        };
        files.sort();
        Ok(files)
    })
    .await
    .unwrap_or_default();
    if files.is_empty() {
        return None;
    }
    let listed = match runner.run(LAUNCHCTL, &["list".to_string()]).await {
        Ok(ran) if ran.ok() => ran.stdout,
        Ok(ran) => {
            tracing::warn!(code = ?ran.code, stderr = %ran.stderr.trim(), "launchctl list failed");
            String::new()
        }
        Err(error) => {
            tracing::warn!(%error, "launchctl list did not run");
            String::new()
        }
    };
    let mut rows = Vec::new();
    for file in files {
        let path = file.display().to_string();
        let args = [
            "-convert".to_string(),
            "json".to_string(),
            "-o".to_string(),
            "-".to_string(),
            path.clone(),
        ];
        let job: serde_json::Value = match runner.run(PLUTIL, &args).await {
            Ok(ran) if ran.ok() => serde_json::from_str(&ran.stdout).unwrap_or_else(|error| {
                tracing::warn!(%error, file = %path, "plutil gave no JSON");
                serde_json::Value::Null
            }),
            Ok(ran) => {
                tracing::warn!(code = ?ran.code, stderr = %ran.stderr.trim(), file = %path, "plutil failed");
                serde_json::Value::Null
            }
            Err(error) => {
                tracing::warn!(%error, file = %path, "plutil did not run");
                serde_json::Value::Null
            }
        };
        let stem = file.file_stem().and_then(|stem| stem.to_str()).unwrap_or_default();
        let label = job["Label"].as_str().unwrap_or(stem).to_string();
        rows.push(job_row(&label, &job, &listed, path));
    }
    rows.sort_by(|a, b| a.title.cmp(&b.title));
    Some(pb::AccessGroup {
        id: "jobs".to_string(),
        title: "Starts by itself".to_string(),
        note: "launchd starts these as you. See them in System Settings → General → Login Items & Extensions.".to_string(),
        settings_url: LOGIN_ITEMS_PAGE.to_string(),
        rows,
    })
}

/// One job: what it runs, when launchd starts it, and its line of
/// `launchctl list` ("PID Status Label"; the PID is "-" when it does not run).
fn job_row(label: &str, job: &serde_json::Value, listed: &str, path: String) -> pb::AccessRow {
    let words: Vec<&str> = job["ProgramArguments"]
        .as_array()
        .map(|args| args.iter().filter_map(|arg| arg.as_str()).collect())
        .unwrap_or_default();
    let program = if words.is_empty() {
        job["Program"].as_str().unwrap_or_default().to_string()
    } else {
        words.join(" ")
    };
    let at_login = job["RunAtLoad"].as_bool().unwrap_or(false);
    // `KeepAlive` is true, or a dictionary of when: both start it again.
    let again = job["KeepAlive"].as_bool().unwrap_or(job["KeepAlive"].is_object());
    let when = match (at_login, again) {
        (true, true) => "Starts at login, and again if it stops.",
        (true, false) => "Starts at login.",
        (false, true) => "Starts again if it stops.",
        (false, false) => "Starts when asked.",
    };
    let detail = if program.is_empty() {
        when.to_string()
    } else {
        format!("Runs {program}. {when}")
    };
    let pid = listed.lines().find_map(|line| {
        let mut fields = line.split_whitespace();
        let pid = fields.next()?;
        (fields.nth(1)? == label).then_some(pid)
    });
    let (state, on) = match pid {
        Some(pid) if pid.parse::<u32>().is_ok() => ("Running", true),
        Some(_) => ("Not running", false),
        None => ("Not loaded", false),
    };
    pb::AccessRow {
        key: label.to_string(),
        title: label.to_string(),
        detail,
        state: state.to_string(),
        on,
        path,
        changed_ms: 0,
    }
}

/// A folder of the group "Folders".
pub(crate) struct Folder {
    pub key: String,
    pub title: String,
    pub detail: String,
    pub path: PathBuf,
}

/// The group "Folders" (21.2). `mac`: the note names the permissions above.
pub(crate) fn folders_group(user: &str, mac: bool, folders: Vec<Folder>) -> pb::AccessGroup {
    let within = if mac { ", within the macOS permissions" } else { "" };
    pb::AccessGroup {
        id: "folders".to_string(),
        title: "Folders".to_string(),
        note: format!(
            "The engine, its chats and its terminals run as {user}: they can open any file {user} can{within}. Bastion itself uses these folders."
        ),
        settings_url: String::new(),
        rows: folders
            .into_iter()
            .map(|folder| pb::AccessRow {
                key: folder.key,
                title: folder.title,
                detail: folder.detail,
                state: String::new(),
                on: false,
                path: folder.path.display().to_string(),
                changed_ms: 0,
            })
            .collect(),
    }
}

impl Engine {
    /// `read_access` (21.1, 21.2): what Bastion can reach on this machine
    /// now. What cannot be read is left out or says so; it is never an
    /// error.
    pub(crate) async fn read_access(&self) -> Result<pb::Access, EngineError> {
        let runner = self.machine_runner();
        let os = runner.os();
        let mac = os == "macos";
        let home = self.inner.options.home.clone();
        let user = std::env::var("USER")
            .ok()
            .filter(|user| !user.is_empty())
            .or_else(|| home.file_name().and_then(|name| name.to_str()).map(str::to_string))
            .unwrap_or_default();
        let mut groups = Vec::new();
        if mac {
            let clients = clients();
            let user_db = user_tcc(&home);
            let mut tcc = crate::helpers::blocking(move || Ok(read_tcc(&user_db, Path::new(SYSTEM_TCC), &clients))).await?;
            name_targets(&*runner, &mut tcc).await;
            groups.push(permissions_group(&tcc));
            groups.extend(jobs_group(&*runner, &home).await);
        }
        groups.push(folders_group(&user, mac, self.access_folders().await));
        Ok(pb::Access {
            os: os.to_string(),
            user,
            groups,
        })
    }

    /// Bastion's folder, the projects folder, each project's folder, and the
    /// config folder of each agent account that exists on this machine.
    async fn access_folders(&self) -> Vec<Folder> {
        let home = &self.inner.options.home;
        let mut folders = vec![Folder {
            key: "root".to_string(),
            title: "Bastion's folder".to_string(),
            detail: "The engine, its database, its logs, the keys of the Vault and the worktrees of the workspaces.".to_string(),
            path: self.paths().root().to_path_buf(),
        }];
        let projects_folder = self.projects_folder();
        if tokio::fs::metadata(&projects_folder).await.is_ok_and(|meta| meta.is_dir()) {
            folders.push(Folder {
                key: "projects".to_string(),
                title: "Projects folder".to_string(),
                detail: "New projects are made and cloned here.".to_string(),
                path: projects_folder,
            });
        }
        let mut projects = self.store(|store| store.projects()).unwrap_or_else(|error| {
            tracing::warn!(%error, "the projects could not be read for the access list");
            Vec::new()
        });
        projects.sort_by(|a, b| (a.name.to_lowercase(), &a.main_path).cmp(&(b.name.to_lowercase(), &b.main_path)));
        folders.extend(projects.into_iter().map(|project| Folder {
            key: format!("project:{}", project.project_id),
            title: project.name,
            detail: "A project: its chats and terminals work here.".to_string(),
            path: PathBuf::from(project.main_path),
        }));
        let organizations = self.store(|store| store.organizations()).unwrap_or_else(|error| {
            tracing::warn!(%error, "the organizations could not be read for the access list");
            Vec::new()
        });
        for spec in bastion_agent::decode::AGENTS.iter().filter(|spec| !spec.config_folder.is_empty()) {
            let mut accounts: Vec<String> = organizations
                .iter()
                .flat_map(|organization| organization.accounts.iter())
                .filter(|account| account.agent == spec.name && account.name != "a")
                .map(|account| account.name.clone())
                .collect();
            accounts.sort();
            accounts.dedup();
            let name = agent_name(spec.name);
            let found = std::iter::once((home.join(spec.config_folder), name.clone(), "a".to_string())).chain(
                accounts.into_iter().filter_map(|account| {
                    account_folder(home, spec.name, &account).map(|folder| (folder, format!("{name}, account {account}"), account))
                }),
            );
            for (path, title, account) in found {
                if tokio::fs::metadata(&path).await.is_ok_and(|meta| meta.is_dir()) {
                    folders.push(Folder {
                        key: format!("agent:{}:{account}", spec.name),
                        title,
                        detail: format!(
                            "The sign-in, settings and sessions of {name}. Bastion reads them, and changes them only when you ask."
                        ),
                        path,
                    });
                }
            }
        }
        folders
    }
}

/// The names TCC.db gives the engine and the app: the engine's binary as it
/// was started and without its links, and the app's bundle ID.
fn clients() -> Vec<String> {
    let mut clients = vec![APP_ID.to_string()];
    match std::env::current_exe() {
        Ok(exe) => {
            if let Ok(real) = exe.canonicalize() {
                clients.push(real.display().to_string());
            }
            clients.push(exe.display().to_string());
        }
        Err(error) => tracing::warn!(%error, "the engine's own path is not known"),
    }
    clients.dedup();
    clients
}

#[cfg(test)]
mod tests {
    use super::super::runner::fake::FakeRunner;
    use super::*;

    const ENGINE_EXE: &str = "/opt/bastion/bin/bastiond";

    fn tcc_db(path: &Path, rows: &[(&str, &str, &str, i64, i64)]) {
        std::fs::create_dir_all(path.parent().expect("parent")).expect("folder");
        let db = Connection::open(path).expect("db");
        db.execute_batch(
            "CREATE TABLE access (service TEXT NOT NULL, client TEXT NOT NULL, client_type INTEGER NOT NULL, \
             auth_value INTEGER NOT NULL, auth_reason INTEGER NOT NULL, auth_version INTEGER NOT NULL, \
             indirect_object_identifier TEXT NOT NULL DEFAULT 'UNUSED', last_modified INTEGER NOT NULL)",
        )
        .expect("table");
        for (service, client, target, auth, modified) in rows {
            db.execute(
                "INSERT INTO access VALUES (?1, ?2, 1, ?4, 3, 1, ?3, ?5)",
                rusqlite::params![service, client, target, auth, modified],
            )
            .expect("row");
        }
    }

    fn clients() -> Vec<String> {
        vec![ENGINE_EXE.to_string(), APP_ID.to_string()]
    }

    /// charlot on 27 Nov 2026: Full Disk Access in the system's TCC.db,
    /// Documents in the user's, Automation of Finder refused, the app's
    /// microphone, and rows of other programs that are not Bastion's.
    #[tokio::test]
    async fn e2101_permissions_list_full_disk_first_then_the_engines_and_the_apps() {
        let dir = tempfile::tempdir().expect("temp dir");
        let user = user_tcc(dir.path());
        let system = dir.path().join("system/TCC.db");
        tcc_db(
            &user,
            &[
                ("kTCCServiceSystemPolicyDocumentsFolder", ENGINE_EXE, "UNUSED", 2, 1_764_000_000),
                (AUTOMATION, ENGINE_EXE, "com.apple.finder", 0, 1_764_000_100),
                ("kTCCServiceMicrophone", APP_ID, "UNUSED", 2, 1_764_000_200),
                ("kTCCServiceSystemPolicyDesktopFolder", "com.apple.Terminal", "UNUSED", 2, 1),
                ("kTCCServiceSomethingNew", ENGINE_EXE, "UNUSED", 2, 1_764_000_300),
            ],
        );
        tcc_db(
            &system,
            &[
                (FULL_DISK, ENGINE_EXE, "UNUSED", 2, 1_763_000_000),
                ("kTCCServiceAccessibility", "com.anthropic.claudefordesktop", "UNUSED", 2, 1),
            ],
        );
        let mut tcc = read_tcc(&user, &system, &clients());
        let runner = FakeRunner::mac();
        runner.said(MDFIND, 0, "/System/Library/CoreServices/Finder.app\n", "");
        name_targets(&runner, &mut tcc).await;
        assert_eq!(runner.log(), ["mdfind kMDItemCFBundleIdentifier == 'com.apple.finder'"]);
        let group = permissions_group(&tcc);
        let titles: Vec<&str> = group.rows.iter().map(|row| row.title.as_str()).collect();
        assert_eq!(
            titles,
            [
                "Full Disk Access",
                "Documents folder",
                "Automation of Finder",
                "Microphone (Bastion app)",
                "SomethingNew"
            ]
        );
        let full = &group.rows[0];
        assert_eq!(
            (full.state.as_str(), full.on, full.changed_ms),
            ("Allowed", true, 1_763_000_000_000)
        );
        let finder = &group.rows[2];
        assert_eq!((finder.state.as_str(), finder.on), ("Not allowed", false));
        assert_eq!(finder.detail, "The engine, its chats and its terminals may not control Finder.");
        assert_eq!(group.rows[3].detail, "The Bastion app can hear the microphone.");
        assert!(group.note.contains("Change them"), "{}", group.note);
        assert_eq!(group.settings_url, PRIVACY_PAGE);
    }

    /// The 16's Local engine: no Full Disk Access, so macOS keeps the list
    /// from it. The list says so, and never says a folder is refused.
    #[test]
    fn e2101_without_full_disk_access_the_list_says_macos_keeps_it() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp dir");
        let user = user_tcc(dir.path());
        tcc_db(&user, &[("kTCCServiceSystemPolicyDocumentsFolder", ENGINE_EXE, "UNUSED", 2, 1)]);
        std::fs::set_permissions(&user, std::fs::Permissions::from_mode(0o000)).expect("chmod");
        let tcc = read_tcc(&user, &dir.path().join("none.db"), &clients());
        std::fs::set_permissions(&user, std::fs::Permissions::from_mode(0o600)).expect("chmod back");
        assert_eq!(tcc.full_disk, Some(false));
        let group = permissions_group(&tcc);
        assert_eq!(group.rows.len(), 1);
        assert_eq!((group.rows[0].state.as_str(), group.rows[0].on), ("Not allowed", false));
        assert!(group.note.contains("keeps the rest of this list"), "{}", group.note);
        // No TCC.db at all: not known, not refused.
        let none = read_tcc(&dir.path().join("missing.db"), &dir.path().join("none.db"), &clients());
        assert_eq!(permissions_group(&none).rows[0].state, "Not known");
    }

    #[tokio::test]
    async fn e2101_jobs_say_what_they_run_when_and_whether_they_run() {
        let dir = tempfile::tempdir().expect("temp dir");
        let agents = dir.path().join("Library/LaunchAgents");
        std::fs::create_dir_all(&agents).expect("agents");
        std::fs::write(agents.join("com.marclamy.bastion.engine.plist"), "").expect("job");
        std::fs::write(agents.join("com.other.app.plist"), "").expect("other");
        let runner = FakeRunner::mac();
        runner.said(
            PLUTIL,
            0,
            r#"{"Label":"com.marclamy.bastion.engine","ProgramArguments":["/opt/bastion/bin/bastiond","--role","host"],"RunAtLoad":true,"KeepAlive":{"SuccessfulExit":false}}"#,
            "",
        );
        runner.said(
            LAUNCHCTL,
            0,
            "PID\tStatus\tLabel\n812\t0\tcom.marclamy.bastion.engine\n-\t0\tcom.marclamy.bastion.engine.test\n",
            "",
        );
        let group = jobs_group(&runner, dir.path()).await.expect("a group");
        assert_eq!(group.rows.len(), 1);
        let row = &group.rows[0];
        assert_eq!(row.title, "com.marclamy.bastion.engine");
        assert_eq!(
            row.detail,
            "Runs /opt/bastion/bin/bastiond --role host. Starts at login, and again if it stops."
        );
        assert_eq!((row.state.as_str(), row.on), ("Running", true));
        assert!(
            row.path.ends_with("Library/LaunchAgents/com.marclamy.bastion.engine.plist"),
            "{}",
            row.path
        );
        // The same job, stopped, then unloaded.
        let stopped = job_row(
            "com.marclamy.bastion.engine.test",
            &serde_json::Value::Null,
            "-\t0\tcom.marclamy.bastion.engine.test\n",
            String::new(),
        );
        assert_eq!(
            (stopped.state.as_str(), stopped.detail.as_str()),
            ("Not running", "Starts when asked.")
        );
        assert_eq!(
            job_row("com.marclamy.bastion.gone", &serde_json::Value::Null, "", String::new()).state,
            "Not loaded"
        );
        // No job: no group.
        assert!(jobs_group(&runner, &dir.path().join("empty")).await.is_none());
    }

    /// The real list of the Mac it runs on, for the engines of the 16 and
    /// the 14: `cargo test -p bastion-work e2101_live -- --ignored --nocapture`.
    #[tokio::test]
    #[ignore = "reads the TCC.db and launchd of the Mac it runs on"]
    async fn e2101_live_this_mac() {
        let home = PathBuf::from(std::env::var("HOME").expect("HOME"));
        let clients = vec![
            APP_ID.to_string(),
            home.join("Library/Application Support/Bastion/local/bin/bastiond")
                .display()
                .to_string(),
            "/opt/bastion/bin/bastiond".to_string(),
        ];
        let mut tcc = read_tcc(&user_tcc(&home), Path::new(SYSTEM_TCC), &clients);
        let runner = super::super::runner::SystemRunner;
        name_targets(&runner, &mut tcc).await;
        for group in std::iter::once(permissions_group(&tcc)).chain(jobs_group(&runner, &home).await) {
            println!("## {}\n{}", group.title, group.note);
            for row in group.rows {
                println!("- {} [{}] {} {}", row.title, row.state, row.detail, row.path);
            }
        }
    }
}
