//! Card E12. `bastion doctor`: the first checks (ARCHITECTURE.md section 13,
//! item 7). CONTRACTS.md section 9.2 lists them.

use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};

use bastion_core::{Paths, limits};
use bastion_protocol::pb;
use bastion_work::agent_check;

use crate::tool;

/// The result of one check.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Check {
    /// A fixed name, for example "state-folder".
    pub name: String,
    pub ok: bool,
    /// What was found, for people.
    pub detail: String,
}

/// Runs every check of CONTRACTS.md section 9.2, in that order. A check that
/// cannot run is a failed check with the cause in `detail`. It never panics.
pub async fn run_checks(paths: &Paths) -> Vec<Check> {
    vec![state_folder(paths), engine(paths).await, free_disk(paths), terminal_count().await]
}

/// The checks that part 2 adds (CONTRACTS-2.md section 11), after the four
/// of `run_checks`: `store` and `keeper`. Card E31 adds `workspaces` and `tools`.
pub async fn run_checks_part2(paths: &Paths) -> Vec<Check> {
    vec![store(paths), keeper(paths).await, workspaces(paths), tools().await]
}

/// The checks that part 3 adds (CONTRACTS-3.md section 13): `claude` and
/// `chats`; then the check `secrets` of part 4 (CONTRACTS-4.md section 17).
pub async fn run_checks_part3(paths: &Paths) -> Vec<Check> {
    vec![claude(paths).await, chats(paths), check_secrets(paths)]
}

/// Card E58. The checks that part 5 adds (CONTRACTS-5.md 19.1), after
/// those of `run_checks_part3`, in this order: `codex`, then `opencode`.
/// `home` is the home folder of the host user (the config folders of the
/// Codex accounts are under it, 13.1). The tool adds the call to its
/// `doctor` command (`bin/bastion.rs`) when this card is built.
///
/// Each check, for the built-in entry of that name (3.2: `codex` with the
/// command `codex`, `opencode` with `opencode`):
///
/// - The program: `agent_check::find_program` with `state/settings.json`
///   of `paths` and the `PATH` of this process. Not found (no program, or
///   `agent_status` says `found` false): `ok` true (an agent that the owner
///   does not use is no fault), and `detail` "not installed: no
///   <Codex|OpenCode> chat can run".
/// - Found: `agent_check::agent_status` for the account `a` with
///   `AGENT_STATUS_WAIT`. A found program that printed no version: `ok`
///   false, `detail` "<program> --version printed no version". Else `ok`
///   true and `detail` "<version>, tested" or "<version>, not tested with
///   Bastion (tested: <CODEX_TESTED_VERSION|OPENCODE_TESTED_VERSION>)".
/// - For `codex`, then the login of each account: `a`, then each account
///   of the kind `codex` of every organization of the store (by name, each
///   once, in the order of the organizations and then of their accounts),
///   as `; account <name>: logged in`, `logged out` or `unknown` after the
///   detail. The store is opened with `Store::open_read_only`; a store that
///   cannot be read gives the account `a` alone. The
///   login is never `ok` false: a logged-out account is said, not failed.
///
/// No output of a command is shown, but the version.
pub async fn run_checks_part5(paths: &Paths, home: &Path) -> Vec<Check> {
    let settings = read_settings(&paths.settings_file()).await;
    let mut checks = Vec::new();
    // `codex`, then `opencode`: the order of 3.2.
    for agent in bastion_store::agents::built_in_agents() {
        if matches!(agent.agent_id.as_str(), "codex" | "opencode") {
            checks.push(program_check(paths, home, &agent, settings.clone()).await);
        }
    }
    checks
}

/// One check of `run_checks_part5`, named by the `agent_id` of the
/// built-in entry `agent`.
async fn program_check(paths: &Paths, home: &Path, agent: &pb::Agent, settings: Option<serde_json::Value>) -> Check {
    let name = agent.agent_id.as_str();
    let not_installed = || check(name, true, format!("not installed: no {} chat can run", agent.name));
    let agent_id = agent.agent_id.clone();
    let command0 = agent.command.first().cloned().unwrap_or_default();
    let path = std::env::var_os("PATH");
    let found =
        tokio::task::spawn_blocking(move || agent_check::find_program(&agent_id, &command0, settings.as_ref(), path.as_deref())).await;
    let program = match found {
        Ok(Some(program)) => program,
        Ok(None) => return not_installed(),
        Err(error) => return failed(name, format!("the search for the program did not end: {error}")),
    };
    let engine = agent_check::engine_env();
    let first = status_of(agent, "a", &program, &engine, home).await;
    if !first.found {
        return not_installed();
    }
    let tested = if agent.kind() == pb::AgentKind::Codex {
        limits::CODEX_TESTED_VERSION
    } else {
        limits::OPENCODE_TESTED_VERSION
    };
    let (ok, mut detail) = match first.version.as_str() {
        "" => (false, format!("{} --version printed no version", program.display())),
        version if first.tested => (true, format!("{version}, tested")),
        version => (true, format!("{version}, not tested with Bastion (tested: {tested})")),
    };
    if agent.kind() == pb::AgentKind::Codex {
        for account in codex_accounts(paths).await {
            let login = if account == "a" {
                first.login()
            } else {
                status_of(agent, &account, &program, &engine, home).await.login()
            };
            let said = match login {
                pb::AgentLogin::LoggedIn => "logged in",
                pb::AgentLogin::LoggedOut => "logged out",
                pb::AgentLogin::Unknown | pb::AgentLogin::Unspecified => "unknown",
            };
            detail.push_str(&format!("; account {account}: {said}"));
        }
    }
    check(name, ok, detail)
}

/// `agent_check::agent_status` of `program` for one account, with the
/// environment of a chat of that account, in `home`.
async fn status_of(agent: &pb::Agent, account: &str, program: &Path, engine: &[(String, String)], home: &Path) -> pb::AgentStatus {
    let env = agent_check::agent_env(engine, agent, home, account);
    agent_check::agent_status(agent, account, Some(program), &env, home, limits::AGENT_STATUS_WAIT).await
}

/// `a`, then the name of each account of the kind `codex` of every
/// organization, each once, in the order of the organizations and then of
/// their accounts. A store that cannot be read gives `a` alone.
async fn codex_accounts(paths: &Paths) -> Vec<String> {
    let store = paths.store();
    let read =
        tokio::task::spawn_blocking(move || bastion_store::Store::open_read_only(&store).and_then(|store| store.organizations())).await;
    let mut accounts = vec!["a".to_string()];
    match read {
        Ok(Ok(organizations)) => {
            for account in organizations.iter().flat_map(|organization| &organization.accounts) {
                if account.agent == "codex" && !accounts.contains(&account.name) {
                    accounts.push(account.name.clone());
                }
            }
        }
        Ok(Err(error)) => tracing::warn!(%error, "the store cannot be read: the login of account a alone"),
        Err(error) => tracing::warn!(%error, "the read of the store did not end: the login of account a alone"),
    }
    accounts
}

/// `state/settings.json`, parsed. A file that is not there, or that is not
/// JSON, is `None`: the programs are then looked for in the `PATH` alone.
async fn read_settings(file: &Path) -> Option<serde_json::Value> {
    let raw = match tokio::fs::read(file).await {
        Ok(raw) => raw,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return None,
        Err(error) => {
            tracing::warn!(file = %file.display(), %error, "the settings file cannot be read");
            return None;
        }
    };
    serde_json::from_slice(&raw)
        .inspect_err(|error| tracing::warn!(file = %file.display(), %error, "the settings file is not JSON"))
        .ok()
}

/// The check `secrets` (CONTRACTS-4.md section 17): it passes when the
/// folder `state/secrets/` is missing, or has mode 0700 and the file
/// `secrets.json` is missing or has mode 0600 and parses. It fails, with what
/// is wrong, for another mode or a file that does not parse ("The secrets
/// file does not parse. Move it away; the engine then starts with no
/// secrets, and each server asks for its secret again."). It reads no value
/// and prints none: it names the count of slots only. Card E409 adds it to
/// the list of checks.
pub fn check_secrets(paths: &Paths) -> Check {
    const NAME: &str = "secrets";
    let folder = paths.state().join("secrets");
    let file = folder.join("secrets.json");
    let meta = match std::fs::symlink_metadata(&folder) {
        Ok(meta) => meta,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return check(NAME, true, "no secrets folder: no secret is set".to_string());
        }
        Err(error) => return failed(NAME, format!("the secrets folder {}: {error}", folder.display())),
    };
    if !meta.is_dir() {
        return failed(NAME, format!("{} is not a folder", folder.display()));
    }
    let mode = meta.permissions().mode() & 0o777;
    if mode != 0o700 {
        return failed(
            NAME,
            format!("the secrets folder {} has mode {mode:04o} and not 0700", folder.display()),
        );
    }
    let meta = match std::fs::symlink_metadata(&file) {
        Ok(meta) => meta,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return check(NAME, true, "the secrets folder has mode 0700 and no secrets file".to_string());
        }
        Err(error) => return failed(NAME, format!("the secrets file {}: {error}", file.display())),
    };
    let mode = meta.permissions().mode() & 0o777;
    if !meta.is_file() || mode != 0o600 {
        return failed(
            NAME,
            format!("the secrets file {} has mode {mode:04o} and not 0600", file.display()),
        );
    }
    let bytes = match std::fs::read(&file) {
        Ok(bytes) => bytes,
        Err(error) => return failed(NAME, format!("the secrets file {}: {error}", file.display())),
    };
    match secrets_count(&bytes) {
        Some(count) => check(
            NAME,
            true,
            format!("the secrets file has mode 0600, parses, and holds {count} slots"),
        ),
        None => failed(
            NAME,
            "The secrets file does not parse. Move it away; the engine then starts with no secrets, and each server asks for its secret again.",
        ),
    }
}

/// The count of slots of a file of the form of CONTRACTS-4.md 7.1, or
/// `None` when it has another form. No value is looked at but for its type,
/// and no error text is kept: a serde error can quote a value.
fn secrets_count(bytes: &[u8]) -> Option<usize> {
    let json: serde_json::Value = serde_json::from_slice(bytes).ok()?;
    if json.get("version")?.as_u64()? != 1 {
        return None;
    }
    let secrets = json.get("secrets")?.as_object()?;
    secrets.values().all(serde_json::Value::is_string).then_some(secrets.len())
}

/// The check `host-key` (CONTRACTS-7.md 3.1, 8.2): it passes when
/// `state/host_key.p8` (`bastion_net::keys::key_file`) is missing (the next
/// start of the engine makes it), or has mode 0600 and parses as a host key
/// (`HostKey::from_pkcs8`); the detail then holds the fingerprint of its
/// public key (64 lower-case hex characters). It fails, with what is wrong,
/// for another mode, a file that does not parse, or a symbolic link (the
/// engine refuses a link and would not start), and changes nothing. It
/// prints nothing of the private key. Card E706 adds it to the list of
/// checks.
pub fn check_host_key(paths: &Paths) -> Check {
    const NAME: &str = "host-key";
    let file = bastion_net::keys::key_file(&paths.state());
    let meta = match std::fs::symlink_metadata(&file) {
        Ok(meta) => meta,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return check(NAME, true, format!("no host key at {}: the next start makes it", file.display()));
        }
        Err(error) => return failed(NAME, format!("the host key file {}: {error}", file.display())),
    };
    if meta.file_type().is_symlink() {
        return failed(NAME, format!("the host key file {} is a link", file.display()));
    }
    let mode = meta.permissions().mode() & 0o777;
    if mode != 0o600 {
        return failed(
            NAME,
            format!("the host key file {} has mode {mode:04o} and not 0600", file.display()),
        );
    }
    let bytes = match std::fs::read(&file) {
        Ok(bytes) => bytes,
        Err(error) => return failed(NAME, format!("the host key file {}: {error}", file.display())),
    };
    match bastion_net::keys::HostKey::from_pkcs8(&bytes) {
        Ok(key) => check(
            NAME,
            true,
            format!("the host key file {} parses; fingerprint {}", file.display(), key.fingerprint()),
        ),
        Err(error) => failed(
            NAME,
            format!("the host key file {} does not parse: {}", file.display(), error.message),
        ),
    }
}

/// The agent is found, and `claude --version` prints its version. That
/// asks the vendor nothing: it uses no usage of an account.
// ponytail: the PATH of this command, as for `tools`.
async fn claude(paths: &Paths) -> Check {
    let program = match bastion_work::chats::claude_program(paths) {
        Ok(program) => program,
        Err(error) => return failed("claude", format!("{}. No chat can run", error.message)),
    };
    let run = bastion_work::tools::run(
        Path::new(&program),
        &["--version"],
        Path::new("/"),
        &[],
        bastion_core::limits::TOOL_TIMEOUT,
    )
    .await;
    match run {
        Ok(done) if done.success() && !done.stdout.trim().is_empty() => check(
            "claude",
            true,
            format!("{program}: {}", done.stdout.lines().next().unwrap_or_default().trim()),
        ),
        Ok(done) => failed("claude", format!("{program} --version printed no version: {}", done.stderr.trim())),
        Err(error) => failed("claude", format!("{program} --version did not run: {}", error.message)),
    }
}

/// The journal of every chat reads to its end, and none has a torn end.
/// Nothing is changed: the engine cuts a torn end at its next start.
// ponytail: every journal is read in full. A check of the newest segment
// only when the chats of a host make this slow.
fn chats(paths: &Paths) -> Check {
    let chats = match bastion_store::Store::open_read_only(&paths.store()).and_then(|store| store.chats()) {
        Ok(chats) => chats,
        Err(error) => return failed("chats", error),
    };
    let (mut records, mut faults) = (0, Vec::new());
    for chat in &chats {
        match bastion_work::chats::check_journal(&paths.chat(&chat.chat_id)) {
            Ok((count, 0)) => records += count,
            Ok((_, torn)) => faults.push(format!(
                "the journal of chat {} has {torn} bytes that are no record at its end",
                chat.chat_id
            )),
            Err(error) => faults.push(format!("the journal of chat {} does not read: {}", chat.chat_id, error.message)),
        }
    }
    let cut = chats.iter().filter(|chat| chat.cuts > 0).count();
    if faults.is_empty() {
        check(
            "chats",
            true,
            format!(
                "{} chats, {records} records, every journal reads. {cut} lost an end before",
                chats.len()
            ),
        )
    } else {
        failed("chats", faults.join(". "))
    }
}

/// The database opens, and its version is the one of this build, or a
/// newer one that this build uses as it is (CONTRACTS-2.md 2.1).
fn store(paths: &Paths) -> Check {
    let path = paths.store();
    if !path.exists() {
        return failed(
            "store",
            format!("no store at {}. Did an engine of part 2 ever run on this root?", path.display()),
        );
    }
    let read = bastion_store::Store::open_read_only(&path).and_then(|store| Ok((store.version()?, store.check_newer())));
    match read {
        Ok((version, _)) if version == bastion_store::SCHEMA_VERSION => check("store", true, format!("the store has version {version}")),
        Ok((version, Ok(()))) if version > bastion_store::SCHEMA_VERSION => check(
            "store",
            true,
            format!(
                "the store has version {version}, from a newer build. Its changes after version {} only add: this build uses it as it is",
                bastion_store::SCHEMA_VERSION
            ),
        ),
        Ok((_, Err(error))) => failed("store", error),
        Ok((version, Ok(()))) => failed(
            "store",
            format!(
                "the store has version {version}, and this build knows version {}",
                bastion_store::SCHEMA_VERSION
            ),
        ),
        Err(error) => failed("store", error),
    }
}

/// The Keeper answers `list`. No Keeper at all is not a fault: the terminals
/// then end with the engine, and the detail says so.
async fn keeper(paths: &Paths) -> Check {
    let socket = paths.keeper_socket();
    if !socket.exists() {
        return check(
            "keeper",
            true,
            "no Keeper runs on this root: the terminals end with the engine".to_string(),
        );
    }
    let asked = async {
        let client = bastion_term::keeper::KeeperClient::connect(&socket).await?;
        client.list().await
    };
    match asked.await {
        Ok(held) => check("keeper", true, format!("the Keeper holds {} descriptors", held.len())),
        Err(error) => failed(
            "keeper",
            format!("the socket {} is there and no Keeper answers: {error}", socket.display()),
        ),
    }
}

/// No orphan of CONTRACTS-2.md 6.6. Nothing is ever deleted for one.
fn workspaces(paths: &Paths) -> Check {
    let store = match bastion_store::Store::open_read_only(&paths.store()) {
        Ok(store) => store,
        Err(error) => return failed("workspaces", error),
    };
    let count = match store.workspaces() {
        Ok(all) => all.len(),
        Err(error) => return failed("workspaces", error),
    };
    let orphans = bastion_work::engine::Engine::orphans_of(&store, paths);
    if orphans.is_empty() {
        check("workspaces", true, format!("{count} workspaces, no orphan"))
    } else {
        failed("workspaces", orphans.join(". "))
    }
}

// ------------------------------------------------------------- part 8

/// The checks that part 8 adds (CONTRACTS-8.md 6.1, 7.10, 13): `service`
/// and `moves`, after the others. Every `bastion doctor` runs this; until
/// card E810 is built it gives no check (a hook on the path of every
/// doctor is never `not_built`). Card E810 makes it
/// `vec![check_service(paths, &ServicePrograms::default()).await,
/// check_moves(paths)]`, and the check `tools` use `git_new_enough`.
pub async fn run_checks_part8(paths: &Paths) -> Vec<Check> {
    vec![check_service(paths, &ServicePrograms::default()).await, check_moves(paths)]
}

/// The programs of the check `service`. `Default` is the fixed set of this
/// OS: `/bin/launchctl`, `/usr/bin/systemctl` (or `/bin/systemctl` when only
/// that one exists), `/usr/bin/loginctl`. A test gives scripts.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ServicePrograms {
    pub launchctl: PathBuf,
    pub systemctl: PathBuf,
    pub loginctl: PathBuf,
}

impl Default for ServicePrograms {
    fn default() -> ServicePrograms {
        let systemctl = ["/usr/bin/systemctl", "/bin/systemctl"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.exists())
            .unwrap_or_else(|| PathBuf::from("/usr/bin/systemctl"));
        ServicePrograms {
            launchctl: PathBuf::from("/bin/launchctl"),
            systemctl,
            loginctl: PathBuf::from("/usr/bin/loginctl"),
        }
    }
}

/// Card E810. The check `service` (CONTRACTS-8.md 6.1): `state/service.json`
/// (`{"engine": "<label or unit>", "keeper": "<label or unit>"}`, written by
/// an install, 4.3). With no such file (the Local engine, a hand start) it
/// passes with "no service". On a Mac: `launchctl print gui/<uid>/<label>`
/// of both jobs answers with status 0. On Linux: `systemctl --user
/// is-active --quiet <unit>` of both units, and `loginctl show-user <user>
/// -p Linger --value` is `yes`. A file that does not parse, or a value that
/// is not a label of 5.3 (`[A-Za-z0-9.-]`, no other character), fails with
/// its cause. The detail names each job or unit and what was found.
pub async fn check_service(paths: &Paths, programs: &ServicePrograms) -> Check {
    let file = paths.service_file();
    // A FIFO or a folder must not make doctor wait: only a plain file is read.
    match tokio::fs::metadata(&file).await {
        Ok(meta) if meta.is_file() => {}
        Ok(_) => return failed("service", format!("{} is not a file", file.display())),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return check("service", true, "no service".to_string());
        }
        Err(error) => return failed("service", format!("{} cannot be read: {error}", file.display())),
    }
    let text = match tokio::fs::read_to_string(&file).await {
        Ok(text) => text,
        Err(error) => return failed("service", format!("{} cannot be read: {error}", file.display())),
    };
    let (engine, keeper) = match service_names(&text) {
        Ok(names) => names,
        Err(cause) => return failed("service", format!("{}: {cause}", paths.service_file().display())),
    };
    let mut found = Vec::new();
    let mut ok = true;
    for name in [&engine, &keeper] {
        let (alive, said) = job_alive(programs, name).await;
        ok &= alive;
        found.push(format!("{name} {said}"));
    }
    if !cfg!(target_os = "macos") {
        let (linger, said) = linger_on(programs).await;
        ok &= linger;
        found.push(format!("linger {said}"));
    }
    check("service", ok, found.join(", "))
}

/// The labels or units of `state/service.json`, each in the form of 5.3 for
/// its role: Mac `com.marclamy.bastion.<role>` and Linux `bastion-<role>.service`,
/// each with an optional suffix of 1 to 16 characters of `[a-z0-9]` (joined
/// by `.` on a Mac, by `-` on Linux). The engine and the Keeper differ.
fn service_names(text: &str) -> Result<(String, String), String> {
    let value: serde_json::Value = serde_json::from_str(text).map_err(|error| format!("does not parse: {error}"))?;
    let mut names = Vec::new();
    for key in ["engine", "keeper"] {
        let name = value
            .get(key)
            .and_then(serde_json::Value::as_str)
            .ok_or_else(|| format!("has no text \"{key}\""))?;
        if !is_label(name, key, cfg!(target_os = "macos")) {
            return Err(format!("\"{key}\" is not the label of 5.3 for the {key}"));
        }
        names.push(name.to_string());
    }
    let keeper = names.pop().unwrap_or_default();
    let engine = names.pop().unwrap_or_default();
    Ok((engine, keeper))
}

fn is_label(name: &str, role: &str, mac: bool) -> bool {
    let (base, joint, tail) = if mac {
        (format!("com.marclamy.bastion.{role}"), '.', "")
    } else {
        (format!("bastion-{role}"), '-', ".service")
    };
    let Some(rest) = name.strip_suffix(tail).and_then(|n| n.strip_prefix(base.as_str())) else {
        return false;
    };
    match rest.strip_prefix(joint) {
        None => rest.is_empty(),
        Some(suffix) => (1..=16).contains(&suffix.len()) && suffix.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit()),
    }
}

/// What a program that exited with a status other than `known` said.
fn said_status(done: &bastion_work::tools::ToolRun, known: &[i32]) -> String {
    match done.status {
        Some(code) if known.contains(&code) => "is not there".to_string(),
        other => {
            let last = done.stderr.lines().last().unwrap_or_default().trim();
            let code = other.map_or("a signal".to_string(), |c| c.to_string());
            format!("failed with status {code}: {last:?}")
        }
    }
}

/// Asks the OS whether one job or unit is there. The text says what was found.
async fn job_alive(programs: &ServicePrograms, name: &str) -> (bool, String) {
    let (program, args): (&Path, Vec<String>) = if cfg!(target_os = "macos") {
        let target = format!("gui/{}/{name}", rustix::process::getuid().as_raw());
        (&programs.launchctl, vec!["print".to_string(), target])
    } else {
        let args = ["--user", "is-active", "--quiet", name].map(String::from);
        (&programs.systemctl, args.to_vec())
    };
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match bastion_work::tools::run(program, &args, Path::new("/"), &[], limits::TOOL_TIMEOUT).await {
        Ok(done) if done.success() => (true, if cfg!(target_os = "macos") { "loaded" } else { "active" }.to_string()),
        Ok(done) => (false, said_status(&done, if cfg!(target_os = "macos") { &[113] } else { &[3, 4] })),
        Err(error) => (false, format!("could not be asked: {}", error.message)),
    }
}

/// Linux: the user manager stays after the last login (`Linger=yes`).
async fn linger_on(programs: &ServicePrograms) -> (bool, String) {
    let user = rustix::process::getuid().as_raw().to_string();
    let args = ["show-user", user.as_str(), "-p", "Linger", "--value"];
    match bastion_work::tools::run(&programs.loginctl, &args, Path::new("/"), &[], limits::TOOL_TIMEOUT).await {
        Ok(done) if done.success() && done.stdout.trim() == "yes" => (true, "yes".to_string()),
        Ok(done) if done.success() => (false, format!("is {:?}, not yes", done.stdout.trim())),
        Ok(done) => (false, said_status(&done, &[])),
        Err(error) => (false, format!("could not be asked: {}", error.message)),
    }
}

/// Card E810. The check `moves` (CONTRACTS-8.md 7.10): every folder of
/// `state/moves/` has a row of `move` in the store (read only); then it
/// passes, and the detail counts the folders `old-copy/` and `kept-shared/`
/// kept on purpose. It fails, naming each folder, for a folder of
/// `state/moves/` with no row. No `state/moves/` passes with nothing to
/// count. Nothing is ever removed.
pub fn check_moves(paths: &Paths) -> Check {
    let unread = |error: std::io::Error| failed("moves", format!("{} cannot be read: {error}", paths.moves().display()));
    let entries = match std::fs::read_dir(paths.moves()) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return check("moves", true, "0 old-copy, 0 kept-shared".to_string());
        }
        Err(error) => return unread(error),
    };
    let mut folders = Vec::new();
    for entry in entries {
        // `file_type` comes from the listing: no stat that could fail unseen.
        match entry.and_then(|entry| Ok((entry.file_type()?, entry.file_name()))) {
            Ok((kind, name)) if kind.is_dir() => folders.push(name.to_string_lossy().into_owned()),
            Ok(_) => {}
            Err(error) => return unread(error),
        }
    }
    if folders.is_empty() {
        return check("moves", true, "0 old-copy, 0 kept-shared".to_string());
    }
    folders.sort();
    let rows = match bastion_store::Store::open_read_only(&paths.store()).and_then(|store| store.moves()) {
        Ok(rows) => rows,
        Err(error) => return failed("moves", format!("the rows of move cannot be read: {error}")),
    };
    let orphans: Vec<String> = folders
        .iter()
        .filter(|name| !rows.iter().any(|row| &row.move_id == *name))
        .map(|name| format!("{name:?}"))
        .collect();
    if !orphans.is_empty() {
        let more = orphans.len().saturating_sub(MOVES_NAMED);
        let shown = orphans[..orphans.len() - more].join(", ");
        let tail = if more > 0 { format!(" and {more} more") } else { String::new() };
        return failed("moves", format!("no move row for: {shown}{tail}"));
    }
    let mut counts = [0, 0];
    for name in &folders {
        for (count, inner) in counts.iter_mut().zip(["old-copy", "kept-shared"]) {
            match std::fs::metadata(paths.move_folder(name).join(inner)) {
                Ok(meta) if meta.is_dir() => *count += 1,
                Ok(_) => {}
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                Err(error) => return failed("moves", format!("{name:?}/{inner} cannot be read: {error}")),
            }
        }
    }
    check("moves", true, format!("{} old-copy, {} kept-shared", counts[0], counts[1]))
}

/// How many folders with no row the check `moves` names before "and n more".
const MOVES_NAMED: usize = 5;

/// Card E810. True when the first line of `git --version` (`git version
/// 2.39.5 (Apple Git-154)`) names `GIT_MIN_VERSION` or later (CONTRACTS-8.md
/// 12, 13: the number of CONTRACTS-2.md 11, now named). False for a line
/// that does not parse.
pub fn git_new_enough(version_line: &str) -> bool {
    let mut words = version_line.split_whitespace();
    words.next() == Some("git")
        && words.next() == Some("version")
        && git_version(version_line).is_some_and(|version| version >= limits::GIT_MIN_VERSION)
}

/// `major.minor` in the first line of `git --version`.
fn git_version(line: &str) -> Option<(u32, u32)> {
    let mut numbers = line.split_whitespace().nth(2)?.split('.');
    Some((numbers.next()?.parse().ok()?, numbers.next()?.parse().ok()?))
}

/// `git` and `gh` are in the PATH of this command, and git is `GIT_MIN_VERSION`
/// or later (the engine uses `rev-parse --path-format`).
// ponytail: the PATH of this command, not the one of the engine. Under
// launchd the two can differ: the deploy script writes the PATH of the job.
async fn tools() -> Check {
    let tools = match bastion_work::tools::Tools::find(&std::env::var("PATH").unwrap_or_default()) {
        Ok(tools) => tools,
        Err(error) => return failed("tools", error),
    };
    let mut lines = Vec::new();
    for program in [&tools.git, &tools.gh] {
        let run = bastion_work::tools::run(
            program,
            &["--version"],
            std::path::Path::new("/"),
            &[],
            bastion_core::limits::TOOL_TIMEOUT,
        )
        .await;
        match run {
            Ok(done) if done.success() => lines.push(done.stdout.lines().next().unwrap_or_default().to_string()),
            Ok(done) => return failed("tools", format!("{} --version failed: {}", program.display(), done.stderr.trim())),
            Err(error) => return failed("tools", error),
        }
    }
    if git_new_enough(&lines[0]) {
        check("tools", true, lines.join(", "))
    } else {
        let (major, minor) = limits::GIT_MIN_VERSION;
        failed("tools", format!("git must be {major}.{minor} or later: {}", lines[0]))
    }
}

fn check(name: &str, ok: bool, detail: String) -> Check {
    Check {
        name: name.to_string(),
        ok,
        detail,
    }
}

fn failed(name: &str, cause: impl std::fmt::Display) -> Check {
    check(name, false, cause.to_string())
}

/// `state/` exists, belongs to the user, and has mode 0700.
fn state_folder(paths: &Paths) -> Check {
    const NAME: &str = "state-folder";
    let state = paths.state();
    let meta = match std::fs::metadata(&state) {
        Ok(meta) => meta,
        Err(error) => return failed(NAME, format!("the state folder {}: {error}", state.display())),
    };
    let user = rustix::process::getuid();
    if meta.uid() != user.as_raw() {
        return failed(
            NAME,
            format!(
                "the state folder {} belongs to user {} and not to {}",
                state.display(),
                meta.uid(),
                user.as_raw()
            ),
        );
    }
    let mode = meta.permissions().mode() & 0o777;
    if mode != 0o700 {
        return failed(
            NAME,
            format!("the state folder {} has mode {mode:04o} and not 0700", state.display()),
        );
    }
    check(
        NAME,
        true,
        format!("the state folder {} is owned by the user with mode 0700", state.display()),
    )
}

/// The local socket answers a handshake and a ping. The detail shows the build.
async fn engine(paths: &Paths) -> Check {
    const NAME: &str = "engine";
    let mut client = match tool::connect(paths).await {
        Ok(client) => client,
        Err(error) => return failed(NAME, tool::text_of(error)),
    };
    let build = client.welcome().build.clone();
    let result = client.ping().await;
    client.close().await;
    match result {
        Ok(_) => check(NAME, true, format!("the engine answers a ping; build {build}")),
        Err(error) => failed(NAME, format!("the engine did not answer a ping: {}", tool::text_of(error))),
    }
}

/// The volume of the root has `limits::DISK_LOW_BYTES` free or more.
fn free_disk(paths: &Paths) -> Check {
    const NAME: &str = "free-disk";
    let Some(volume) = nearest_existing(paths.root()) else {
        return failed(NAME, format!("no folder of {} exists", paths.root().display()));
    };
    let free = match rustix::fs::statvfs(&volume) {
        Ok(stat) => stat.f_bavail.saturating_mul(stat.f_frsize),
        Err(error) => return failed(NAME, format!("the volume of {}: {error}", volume.display())),
    };
    let detail = format!("{free} bytes free on {} ({} needed)", volume.display(), limits::DISK_LOW_BYTES);
    check(NAME, free >= limits::DISK_LOW_BYTES, detail)
}

/// The first folder of `path` itself or of a parent that exists.
fn nearest_existing(path: &Path) -> Option<PathBuf> {
    let mut current = path.to_path_buf();
    loop {
        if current.exists() {
            return Some(current);
        }
        match current.parent() {
            Some(parent) if parent != current => current = parent.to_path_buf(),
            _ => return None,
        }
    }
}

/// The PTYs in use and the limit of the system (CONTRACTS.md section 9.2).
async fn terminal_count() -> Check {
    const NAME: &str = "terminal-count";
    match terminal_usage().await {
        Err(cause) => failed(NAME, format!("the limit of the system cannot be read: {cause}")),
        Ok((used, limit)) => {
            let percent = used.saturating_mul(100).checked_div(limit).unwrap_or(0);
            let detail = format!("{used} of {limit} PTYs in use ({percent}%)");
            check(NAME, used.saturating_mul(5) <= limit.saturating_mul(4), detail)
        }
    }
}

/// The PTYs in use and the limit. A failure over 80 percent is the caller's.
async fn terminal_usage() -> Result<(u64, u64), String> {
    #[cfg(target_os = "macos")]
    {
        let output = tokio::process::Command::new("sysctl")
            .args(["-n", "kern.tty.ptmx_max"])
            .output()
            .await
            .map_err(|error| format!("sysctl: {error}"))?;
        if !output.status.success() {
            return Err(format!("sysctl ended with {}", output.status));
        }
        let text = String::from_utf8(output.stdout).map_err(|error| format!("sysctl printed: {error}"))?;
        let limit = text
            .trim()
            .parse::<u64>()
            .map_err(|error| format!("sysctl printed {text:?}: {error}"))?;
        let mut used = 0u64;
        let entries = std::fs::read_dir("/dev").map_err(|error| format!("/dev: {error}"))?;
        for entry in entries {
            let entry = entry.map_err(|error| format!("/dev: {error}"))?;
            if entry.file_name().to_string_lossy().starts_with("ttys") {
                used += 1;
            }
        }
        Ok((used, limit))
    }
    #[cfg(not(target_os = "macos"))]
    {
        let used = std::fs::read_to_string("/proc/sys/kernel/pty/nr")
            .map_err(|error| format!("pty/nr: {error}"))?
            .trim()
            .parse::<u64>()
            .map_err(|error| format!("pty/nr: {error}"))?;
        let limit = std::fs::read_to_string("/proc/sys/kernel/pty/max")
            .map_err(|error| format!("pty/max: {error}"))?
            .trim()
            .parse::<u64>()
            .map_err(|error| format!("pty/max: {error}"))?;
        Ok((used, limit))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn e810_root() -> (tempfile::TempDir, Paths) {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(paths.state()).expect("state");
        (dir, paths)
    }

    #[test]
    fn e810_labels_follow_5_3_for_each_role() {
        assert!(is_label("com.marclamy.bastion.engine", "engine", true));
        assert!(is_label("com.marclamy.bastion.keeper.p8", "keeper", true));
        assert!(!is_label("com.marclamy.bastion.keeper", "engine", true), "the roles differ");
        assert!(!is_label("com.apple.Finder", "engine", true));
        assert!(!is_label("com.marclamy.bastion.engine.a/b", "engine", true));
        assert!(!is_label(
            &format!("com.marclamy.bastion.engine.{}", "a".repeat(17)),
            "engine",
            true
        ));
        assert!(is_label("bastion-engine.service", "engine", false));
        assert!(is_label("bastion-keeper-p8.service", "keeper", false));
        assert!(!is_label("default.target", "engine", false), "not a unit of Bastion");
        assert!(!is_label("bastion-engine", "engine", false), "no .service");
        assert!(!is_label("bastion-engine.service", "keeper", false), "the roles differ");
        assert!(!is_label("bastion-engine-.service", "engine", false));
    }

    #[test]
    fn e810_service_names_refuse_one_name_for_both_roles_and_extra_text() {
        let (engine, keeper) = if cfg!(target_os = "macos") {
            ("com.marclamy.bastion.engine", "com.marclamy.bastion.keeper")
        } else {
            ("bastion-engine.service", "bastion-keeper.service")
        };
        let ok = service_names(&format!(r#"{{"engine": "{engine}", "keeper": "{keeper}", "more": 1}}"#));
        assert_eq!(ok, Ok((engine.to_string(), keeper.to_string())));
        let same = service_names(&format!(r#"{{"engine": "{keeper}", "keeper": "{keeper}"}}"#));
        assert!(same.is_err());
        assert!(service_names(r#"{"engine": "a"}"#).is_err());
        assert!(service_names(r#"{"engine": 3, "keeper": "a"}"#).is_err());
    }

    #[test]
    fn e810_git_line_with_a_tab() {
        assert!(git_new_enough("git\tversion\t2.40.1"));
        assert!(!git_new_enough("git\tversion\t2.1.0"));
    }

    #[test]
    fn e810_moves_ignore_a_file_and_fail_when_unreadable() {
        let (_dir, paths) = e810_root();
        std::fs::create_dir_all(paths.moves()).expect("moves");
        std::fs::write(paths.moves().join("stray.txt"), "x").expect("file");
        assert!(check_moves(&paths).ok);
        // A file where the folder should be: it cannot be read as one.
        let (_other, paths) = e810_root();
        std::fs::write(paths.moves(), "x").expect("file");
        let result = check_moves(&paths);
        assert!(!result.ok, "{result:?}");
    }

    #[test]
    fn e12_the_nearest_existing_folder_walks_up() {
        let dir = std::env::temp_dir();
        let missing = dir.join("bastion-e12-no-such-folder/x/y");
        assert_eq!(nearest_existing(&missing), Some(dir));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e58_the_codex_detail_names_an_account_of_two_rows_once() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path().join("root"));
        let home = dir.path().join("home");
        std::fs::create_dir_all(home.join(".codex-b")).expect("folder");
        std::fs::write(home.join(".codex-b/logged-in"), "").expect("write");
        // `/bin/sh` in the place of `codex`: a program that is not new starts
        // at once (a new script can wait past `AGENT_STATUS_WAIT` for the scan
        // of new files of this Mac). `sh login status` runs the script `login`
        // of its folder, the home folder.
        std::fs::write(home.join("login"), "[ -f \"$CODEX_HOME/logged-in\" ]\n").expect("write");
        std::fs::create_dir_all(paths.state()).expect("state");
        std::fs::write(
            paths.settings_file(),
            r#"{"agent_paths":{"codex":"/bin/sh","opencode":"/no/such/opencode"}}"#,
        )
        .expect("settings");
        let store = bastion_store::Store::open(&paths.store(), 1).expect("store");
        let mut organization = store.first_organization().expect("the first organization");
        for name in ["b", "b"] {
            organization.accounts.push(pb::AgentAccount {
                account_id: bastion_protocol::ids::new_id(),
                agent: "codex".into(),
                name: name.into(),
            });
        }
        store.update_organization(&organization).expect("accounts");
        drop(store);
        let checks = run_checks_part5(&paths, &home).await;
        assert!(
            checks[0].detail.ends_with("; account a: logged out; account b: logged in"),
            "{:?}",
            checks[0]
        );
        assert_eq!(checks[0].detail.matches("account b").count(), 1, "{:?}", checks[0]);
    }

    #[test]
    fn e12_a_missing_state_folder_fails_with_a_cause() {
        let paths = Paths::new("/bastion-e12-no-such-root");
        let found = state_folder(&paths);
        assert!(!found.ok);
        assert!(found.detail.contains("state"));
    }

    /// A public host key of the vectors, for the tests that need a file.
    fn e706_host_pkcs8() -> Vec<u8> {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/keys/vectors.json");
        let vectors: serde_json::Value = serde_json::from_slice(&std::fs::read(path).expect("the vectors")).expect("JSON");
        let text = vectors["host"]["pkcs8"].as_str().expect("pkcs8");
        (0..text.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&text[i..i + 2], 16).expect("hex"))
            .collect()
    }

    #[test]
    fn e706_a_host_key_with_mode_0400_fails() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("state");
        let file = bastion_net::keys::key_file(&paths.state());
        std::fs::write(&file, e706_host_pkcs8()).expect("write");
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o400)).expect("mode");
        let found = check_host_key(&paths);
        assert!(!found.ok, "0400 is not 0600: {}", found.detail);
        assert!(found.detail.contains("0400"), "{}", found.detail);
    }

    #[test]
    fn e706_a_dangling_host_key_link_fails() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("state");
        let file = bastion_net::keys::key_file(&paths.state());
        std::os::unix::fs::symlink("/no/such/host_key.p8", &file).expect("link");
        let found = check_host_key(&paths);
        assert!(!found.ok, "a dangling link is not a missing file: {}", found.detail);
        assert!(found.detail.contains("link"), "{}", found.detail);
    }

    #[test]
    fn e706_a_link_to_a_host_key_fails() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("state");
        let target = paths.state().join("real_key.p8");
        std::fs::write(&target, e706_host_pkcs8()).expect("write");
        std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o600)).expect("mode");
        let file = bastion_net::keys::key_file(&paths.state());
        std::os::unix::fs::symlink(&target, &file).expect("link");
        let found = check_host_key(&paths);
        assert!(!found.ok, "a link fails even to a good key: {}", found.detail);
        assert!(found.detail.contains("link"), "{}", found.detail);
    }

    #[test]
    fn e706_a_host_path_that_cannot_be_read_fails() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        // `state` is a regular file, so the host key path is not reachable and
        // the error is not `NotFound`: it must fail, not pass as missing.
        std::fs::write(paths.state(), b"not a folder").expect("state");
        let found = check_host_key(&paths);
        assert!(!found.ok, "a path that cannot be read is not missing: {}", found.detail);
    }

    #[test]
    fn e810_moves_unsearchable_folder_fails() {
        use std::os::unix::fs::PermissionsExt;
        let (_dir, paths) = e810_root();
        std::fs::create_dir_all(paths.move_folder("orphan")).expect("folder");
        std::fs::set_permissions(paths.moves(), std::fs::Permissions::from_mode(0o600)).expect("mode");
        let result = check_moves(&paths);
        std::fs::set_permissions(paths.moves(), std::fs::Permissions::from_mode(0o700)).expect("mode");
        // As root nothing is refused; the store is missing then, which fails too.
        assert!(!result.ok, "{result:?}");
    }

    /// CONTRACTS-2.md 2.1: an older build on a store whose newer
    /// migrations only add is green; one that does not only add is not. The
    /// newer build is `sqlite3` writing its row and its `user_version`.
    #[test]
    fn e1902_the_store_check_of_an_older_build_on_a_newer_store() {
        let (_dir, paths) = e810_root();
        drop(bastion_store::Store::open(&paths.store(), 1).expect("store"));
        let next = bastion_store::SCHEMA_VERSION + 1;
        let newer = |additive: u8| {
            let sql = format!(
                "INSERT OR REPLACE INTO schema_migrations VALUES ({next}, '0099_later.sql', 'ab', {additive}, 'newer', 1); PRAGMA user_version = {next};"
            );
            let done = std::process::Command::new("/usr/bin/sqlite3")
                .arg(paths.store())
                .arg(sql)
                .status()
                .expect("sqlite3 runs");
            assert!(done.success());
        };
        newer(1);
        let found = store(&paths);
        assert!(found.ok, "{found:?}");
        assert!(found.detail.contains(&format!("version {next}, from a newer build")), "{found:?}");
        newer(0);
        let found = store(&paths);
        assert!(!found.ok, "{found:?}");
        assert!(found.detail.contains("(0099_later.sql) does not only add"), "{found:?}");
    }
}
