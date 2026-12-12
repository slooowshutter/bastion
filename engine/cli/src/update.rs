//! Part 24 (CONTRACTS-24.md section 4): `bastion update`. The host takes the
//! newest release of GitHub by itself. The engine of the role `host` starts
//! this every `UPDATE_LOOK_EVERY` in a process group of its own, so the run
//! lives on while the script stops and starts the engine.
//!
//! One run: look at the newest release, leave when this engine has it (or is
//! a build of a dev Mac), wait for a later run while a chat runs a turn, else
//! download its two files, check them, and install them with the script of
//! `bastion machine` (mode `update`) on this machine. An engine that does not
//! answer after the install is put back with the mode `back`.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use bastion_core::limits::{
    MACHINE_STEP_TIMEOUT, PORT_STABLE, TOOL_TIMEOUT, UPDATE_DOWNLOAD_MAX_BYTES, UPDATE_DOWNLOAD_TIMEOUT, UPDATE_LOCK_STALE,
    UPDATE_LOOK_TIMEOUT,
};
use bastion_core::{ARCH, OS, Paths, RELEASES_URL};
use bastion_work::tools;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::machine_ssh::{self, ENGINE_PLIST, Mode, Target, Values};

/// The programs that a run uses. Fixed paths: the engine's job has a short PATH.
const CURL: &str = "/usr/bin/curl";
const TAR: &str = "/usr/bin/tar";

/// The label of the engine's job, before its test suffix (CONTRACTS-8.md 4.3).
const ENGINE_LABEL: &str = "com.marclamy.bastion.engine";

/// `bastion update`'s options.
#[derive(Debug, Clone, Copy, Default)]
pub struct UpdateArgs {
    /// Install the newest release also on a build of a dev Mac, and also a
    /// version that failed before; the running turns are stopped, as `bastion
    /// machine install --now` does.
    pub now: bool,
}

/// The newest release, as GitHub's API gives it.
#[derive(Debug, Deserialize)]
struct Latest {
    tag_name: String,
    #[serde(default)]
    assets: Vec<Asset>,
}

#[derive(Debug, Deserialize)]
struct Asset {
    name: String,
    browser_download_url: String,
}

/// `state/update.json`: the last install that this tool tried.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Record {
    pub version: u32,
    pub ok: bool,
    pub at_ms: u64,
    /// Why it failed, in words. Empty when it worked.
    #[serde(default)]
    pub text: String,
}

/// What a run does with the newest release.
#[derive(Debug, PartialEq, Eq)]
pub enum Decision {
    /// This engine has it, or a newer one.
    UpToDate,
    /// This engine is not a release: a build that the owner deployed stays
    /// until he asks (`--now`).
    DevBuild,
    /// This version failed before: only `--now` tries it again.
    FailedBefore,
    Install,
}

/// The number of a tag `v<N>`; `None` for any other text.
pub fn release_number(tag: &str) -> Option<u32> {
    let digits = tag.strip_prefix('v')?;
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

/// The archive of a release for an OS and an architecture (CONTRACTS-24.md 1.4).
pub fn archive_name(version: u32, os: &str, arch: &str) -> String {
    format!("bastion-engine-{version}-{os}-{arch}.tar.gz")
}

/// The SHA-256 that a `.sha256` file says: its first word, 64 hex
/// characters, in lower case. `None` for anything else.
pub fn sha_of_text(text: &str) -> Option<String> {
    let word = text.split_whitespace().next()?;
    (word.len() == 64 && word.bytes().all(|byte| byte.is_ascii_hexdigit())).then(|| word.to_ascii_lowercase())
}

/// The test suffix of an engine's label (`state/service.json`): empty for the
/// stable engine. `None` for a label of something else.
pub fn label_suffix(label: &str) -> Option<String> {
    let rest = label.strip_prefix(ENGINE_LABEL)?;
    if rest.is_empty() {
        return Some(String::new());
    }
    let suffix = rest.strip_prefix('.')?;
    let fits = !suffix.is_empty() && suffix.bytes().all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit());
    fits.then(|| suffix.to_string())
}

/// The chats that run a turn now, in the lines of `bastion chat list`: the
/// second word is the state, as the script's `wait_turns` reads it.
pub fn running_turns(list: &str) -> usize {
    list.lines()
        .filter(|line| matches!(line.split_whitespace().nth(1), Some("running" | "starting")))
        .count()
}

/// What to do with the release `latest` when this engine is `installed`.
pub fn decide(installed: u32, latest: u32, record: Option<&Record>, now: bool) -> Decision {
    if latest <= installed {
        return Decision::UpToDate;
    }
    if now {
        return Decision::Install;
    }
    if installed == 0 {
        return Decision::DevBuild;
    }
    if record.is_some_and(|record| record.version == latest && !record.ok) {
        return Decision::FailedBefore;
    }
    Decision::Install
}

/// `bastion update`. Lines for people on `log` (the engine sends them to
/// `state/update.log`). `Ok` when nothing had to happen or the install
/// worked; `Err` with the reason when a step failed.
pub async fn update(paths: &Paths, args: UpdateArgs, log: &mut (dyn Write + Send)) -> Result<(), String> {
    let lock = paths.tmp().join("update.lock");
    take_lock(&lock).await?;
    let result = run(paths, args, log).await;
    if let Err(error) = tokio::fs::remove_file(&lock).await {
        say(log, &format!("the lock {} could not be removed: {error}", lock.display()));
    }
    result
}

async fn run(paths: &Paths, args: UpdateArgs, log: &mut (dyn Write + Send)) -> Result<(), String> {
    let bin = paths.root().join("bin");
    let installed = version_of(&bin.join("bastiond")).await;
    let latest = look(paths).await?;
    let Some(number) = release_number(&latest.tag_name) else {
        return Err(format!("the newest release has the tag {:?}, not v<number>", latest.tag_name));
    };
    let record = read_record(paths).await;
    match decide(installed, number, record.as_ref(), args.now) {
        Decision::UpToDate => {
            say(
                log,
                &format!("up to date: this engine is version {installed}, the newest release is {number}"),
            );
            return Ok(());
        }
        Decision::DevBuild => {
            say(
                log,
                &format!("this engine is a build of a dev Mac: `bastion update --now` installs version {number}"),
            );
            return Ok(());
        }
        Decision::FailedBefore => {
            say(
                log,
                &format!("version {number} failed before: `bastion update --now` tries it again"),
            );
            return Ok(());
        }
        Decision::Install => {}
    }
    if !args.now {
        let turns = turns_now(paths).await?;
        if turns > 0 {
            say(log, &format!("version {number} waits: {turns} chats run a turn"));
            return Ok(());
        }
    }
    say(log, &format!("installs version {number} over version {installed}"));
    let folder = paths.tmp().join(format!("update-{number}"));
    let installed_now = match fetch(paths, &latest, number, &folder).await {
        Ok(build) => install(paths, args, &build, number, log).await,
        Err(failure) => Err(failure),
    };
    if let Err(error) = tokio::fs::remove_dir_all(&folder).await
        && error.kind() != std::io::ErrorKind::NotFound
    {
        say(log, &format!("{} could not be removed: {error}", folder.display()));
    }
    let (ok, text) = match &installed_now {
        Ok(()) => (true, String::new()),
        // A wait for turns is not a fault of the version: a later run tries again.
        Err(failure) if failure.retry => {
            say(log, &failure.text);
            return Ok(());
        }
        // A download that did not finish says nothing about the version.
        Err(failure) if !failure.record => return Err(failure.text.clone()),
        Err(failure) => (false, failure.text.clone()),
    };
    let record = Record {
        version: number,
        ok,
        at_ms: now_ms(),
        text: text.clone(),
    };
    if let Err(error) = write_record(paths, &record).await {
        say(log, &format!("state/update.json could not be written: {error}"));
    }
    if ok {
        say(log, &format!("version {number} runs"));
        Ok(())
    } else {
        Err(text)
    }
}

/// Why an install did not happen. `retry`: nothing is wrong with the
/// version (chats still ran); a later run tries again. `record`: the failure
/// goes to `state/update.json`, so the version is not tried again by itself.
struct Failure {
    text: String,
    retry: bool,
    record: bool,
}

impl Failure {
    fn kept(text: String) -> Failure {
        Failure {
            text,
            retry: false,
            record: true,
        }
    }

    /// The release or its files did not arrive: the next run asks again.
    fn unrecorded(text: String) -> Failure {
        Failure {
            record: false,
            ..Failure::kept(text)
        }
    }
}

impl From<String> for Failure {
    fn from(text: String) -> Failure {
        Failure::kept(text)
    }
}

/// The lock of one run: made with `create_new`. A lock older than
/// `UPDATE_LOCK_STALE` belongs to a run that died, and is taken over.
async fn take_lock(lock: &Path) -> Result<(), String> {
    if let Some(folder) = lock.parent() {
        tokio::fs::create_dir_all(folder)
            .await
            .map_err(|error| format!("{} could not be made: {error}", folder.display()))?;
    }
    for _ in 0..2 {
        match tokio::fs::OpenOptions::new().write(true).create_new(true).open(lock).await {
            Ok(_) => return Ok(()),
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {
                let age = tokio::fs::metadata(lock)
                    .await
                    .and_then(|meta| meta.modified())
                    .ok()
                    .and_then(|at| at.elapsed().ok());
                if age.is_none_or(|age| age < UPDATE_LOCK_STALE) {
                    return Err("another `bastion update` runs".into());
                }
                tokio::fs::remove_file(lock)
                    .await
                    .map_err(|error| format!("the old lock {} could not be removed: {error}", lock.display()))?;
            }
            Err(error) => return Err(format!("the lock {} could not be made: {error}", lock.display())),
        }
    }
    Err("another `bastion update` runs".into())
}

/// `bastiond --version`: 0 for a program that does not say a number (an
/// engine from before part 24, or one that does not run).
async fn version_of(bastiond: &Path) -> u32 {
    match tools::run(bastiond, &["--version"], Path::new("/"), &[], TOOL_TIMEOUT).await {
        Ok(run) if run.success() => run.stdout.trim().parse().unwrap_or(0),
        Ok(_) => 0,
        Err(error) => {
            tracing::warn!(error = %error.message, "the version of {} was not read", bastiond.display());
            0
        }
    }
}

/// The newest release of GitHub.
async fn look(paths: &Paths) -> Result<Latest, String> {
    let seconds = UPDATE_LOOK_TIMEOUT.as_secs().to_string();
    let args = [
        "-fsSL",
        "--max-time",
        &seconds,
        "-H",
        "Accept: application/vnd.github+json",
        RELEASES_URL,
    ];
    let (run, body) = tools::run_to_vec(
        Path::new(CURL),
        &args,
        paths.root(),
        &[],
        UPDATE_LOOK_TIMEOUT + Duration::from_secs(5),
    )
    .await
    .map_err(|error| format!("the look at GitHub did not run: {}", error.message))?;
    if !run.success() {
        return Err(format!("the look at GitHub failed: {}", run.stderr.trim()));
    }
    serde_json::from_slice(&body).map_err(|error| format!("GitHub's answer is not a release: {error}"))
}

/// Downloads the archive of `version` for this machine and its `.sha256`
/// into `folder` (made new), checks them, and leaves `bastiond` and
/// `bastion` in `state/tmp/install`. The build that `bastiond --build` says.
async fn fetch(paths: &Paths, latest: &Latest, version: u32, folder: &Path) -> Result<String, Failure> {
    let name = archive_name(version, OS, ARCH);
    let url_of = |wanted: &str| {
        latest
            .assets
            .iter()
            .find(|asset| asset.name == wanted)
            .map(|asset| asset.browser_download_url.clone())
            .ok_or_else(|| format!("version {version} has no file {wanted}"))
    };
    let (archive_url, sha_url) = (
        url_of(&name).map_err(Failure::unrecorded)?,
        url_of(&format!("{name}.sha256")).map_err(Failure::unrecorded)?,
    );
    remove_folder(folder).await?;
    make_private_folder(folder).await?;
    let archive = folder.join(&name);
    let sha_file = folder.join(format!("{name}.sha256"));
    download(&archive_url, &archive).await.map_err(Failure::unrecorded)?;
    download(&sha_url, &sha_file).await.map_err(Failure::unrecorded)?;
    let said = tokio::fs::read_to_string(&sha_file)
        .await
        .map_err(|error| format!("{} could not be read: {error}", sha_file.display()))?;
    let wanted = sha_of_text(&said).ok_or_else(|| format!("{name}.sha256 holds no SHA-256"))?;
    let found = sha256_of(&archive).await?;
    if found != wanted {
        return Err(format!("{name} is not the file of the release: its SHA-256 is {found}, not {wanted}").into());
    }
    let unpacked = folder.join("x");
    make_private_folder(&unpacked).await?;
    let (archive_text, unpacked_text) = (archive.to_string_lossy(), unpacked.to_string_lossy());
    let run = tools::run(
        Path::new(TAR),
        &["-xzf", &archive_text, "-C", &unpacked_text],
        folder,
        &[],
        TOOL_TIMEOUT,
    )
    .await
    .map_err(|error| format!("tar did not run: {}", error.message))?;
    if !run.success() {
        return Err(format!("{name} could not be unpacked: {}", run.stderr.trim()).into());
    }
    check_unpacked(&unpacked).await?;
    let bastiond = unpacked.join("bastiond");
    let said = version_of(&bastiond).await;
    if said != version {
        return Err(format!("the bastiond of version {version} says it is version {said}").into());
    }
    let run = tools::run(&bastiond, &["--build"], folder, &[], TOOL_TIMEOUT)
        .await
        .map_err(|error| format!("bastiond --build did not run: {}", error.message))?;
    let build = run.stdout.trim().to_string();
    if !run.success() || build.is_empty() || build.len() > 64 || !build.bytes().all(|byte| byte.is_ascii_alphanumeric()) {
        return Err(format!("the bastiond of version {version} gives no build").into());
    }
    // Where the script takes the programs from (`$staged`, CONTRACTS-8.md 4.3).
    let staged = paths.tmp().join("install");
    remove_folder(&staged).await?;
    make_private_folder(&staged).await?;
    for program in ["bastiond", "bastion"] {
        tokio::fs::rename(unpacked.join(program), staged.join(program))
            .await
            .map_err(|error| format!("{program} could not be staged: {error}"))?;
    }
    Ok(build)
}

/// The archive holds `bastiond` and `bastion`, both plain files, and
/// nothing else: a link or a folder could reach outside the root.
async fn check_unpacked(unpacked: &Path) -> Result<(), String> {
    let mut entries = tokio::fs::read_dir(unpacked)
        .await
        .map_err(|error| format!("{} could not be read: {error}", unpacked.display()))?;
    let mut names = Vec::new();
    while let Some(entry) = entries
        .next_entry()
        .await
        .map_err(|error| format!("{} could not be read: {error}", unpacked.display()))?
    {
        let kind = entry
            .file_type()
            .await
            .map_err(|error| format!("{} could not be read: {error}", entry.path().display()))?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if !kind.is_file() {
            return Err(format!("the archive holds {name}, which is not a plain file"));
        }
        names.push(name);
    }
    names.sort();
    if names != ["bastion", "bastiond"] {
        return Err(format!("the archive holds {names:?}, not bastiond and bastion"));
    }
    Ok(())
}

async fn download(url: &str, to: &Path) -> Result<(), String> {
    let (seconds, most) = (UPDATE_DOWNLOAD_TIMEOUT.as_secs().to_string(), UPDATE_DOWNLOAD_MAX_BYTES.to_string());
    let to_text = to.to_string_lossy();
    let args = ["-fsSL", "--max-time", &seconds, "--max-filesize", &most, "-o", &to_text, url];
    let folder = to.parent().unwrap_or(Path::new("/"));
    let run = tools::run(
        Path::new(CURL),
        &args,
        folder,
        &[],
        UPDATE_DOWNLOAD_TIMEOUT + Duration::from_secs(5),
    )
    .await
    .map_err(|error| format!("the download of {url} did not run: {}", error.message))?;
    if !run.success() {
        return Err(format!("the download of {url} failed: {}", run.stderr.trim()));
    }
    Ok(())
}

async fn sha256_of(file: &Path) -> Result<String, String> {
    let file = file.to_path_buf();
    tokio::task::spawn_blocking(move || {
        let mut reader = std::fs::File::open(&file).map_err(|error| format!("{} could not be read: {error}", file.display()))?;
        let mut hasher = Sha256::new();
        let mut buffer = vec![0u8; 64 * 1024];
        loop {
            let read =
                std::io::Read::read(&mut reader, &mut buffer).map_err(|error| format!("{} could not be read: {error}", file.display()))?;
            if read == 0 {
                break;
            }
            hasher.update(&buffer[..read]);
        }
        Ok(hasher.finalize().iter().map(|byte| format!("{byte:02x}")).collect())
    })
    .await
    .map_err(|error| format!("the SHA-256 did not run: {error}"))?
}

/// The script's mode `update` on this machine, then `back` when the engine
/// did not come up on the new programs.
async fn install(paths: &Paths, args: UpdateArgs, build: &str, version: u32, log: &mut (dyn Write + Send)) -> Result<(), Failure> {
    let target = this_machine(paths).await.map_err(Failure::kept)?;
    let job_path =
        machine_ssh::job_path(ENGINE_PLIST).ok_or_else(|| Failure::kept("the service template of Bastion has no PATH".into()))?;
    let values = Values {
        job_path: job_path.clone(),
        build: build.to_string(),
        now: args.now,
        name: String::new(),
    };
    let word = match run_mode(Mode::Update, &target, &values, log).await {
        Ok(()) => return Ok(()),
        Err(word) => word,
    };
    let text = |what: &str| format!("version {version} was not installed: {what}");
    match word.as_str() {
        // Chats still ran after `MACHINE_TURN_WAIT`: nothing moved.
        "turns" => Err(Failure {
            text: format!("version {version} waits: chats still ran a turn"),
            retry: true,
            record: false,
        }),
        // Refused before a program moved.
        "root_owner" | "build" | "codesign" => Err(Failure::kept(text(&word))),
        // The programs moved: the engine of before comes back.
        _ => {
            say(
                log,
                &format!("version {version} did not come up ({word}): the engine of before comes back"),
            );
            let back = Values {
                job_path,
                build: String::new(),
                now: true,
                name: String::new(),
            };
            match run_mode(Mode::Back, &target, &back, log).await {
                Ok(()) => Err(Failure::kept(format!(
                    "version {version} did not start ({word}), so the engine of before runs again"
                ))),
                Err(again) => Err(Failure::kept(format!(
                    "version {version} did not start ({word}), and the engine of before did not come back ({again}): run `bastion doctor` on this Mac"
                ))),
            }
        }
    }
}

/// This machine as the script sees it: its root, and the suffix of its
/// engine's label from `state/service.json`.
async fn this_machine(paths: &Paths) -> Result<Target, String> {
    let root = paths
        .root()
        .to_str()
        .ok_or_else(|| format!("the root {} is not UTF-8", paths.root().display()))?
        .to_string();
    let service = paths.service_file();
    let raw = tokio::fs::read(&service)
        .await
        .map_err(|error| format!("{} could not be read: {error}", service.display()))?;
    let value: serde_json::Value = serde_json::from_slice(&raw).map_err(|error| format!("{} is not JSON: {error}", service.display()))?;
    let label = value.get("engine").and_then(|label| label.as_str()).unwrap_or_default();
    let suffix = label_suffix(label).ok_or_else(|| format!("{} names the engine {label:?}", service.display()))?;
    Ok(Target {
        ssh_name: String::new(),
        in_root: root.starts_with("/tmp/") || root.starts_with("/private/tmp/"),
        test: !suffix.is_empty(),
        root,
        port: PORT_STABLE,
        suffix,
        ssh_config: None,
    })
}

/// One run of the script here. `Err` holds the word after its last `fail`,
/// or a text when there was none.
async fn run_mode(mode: Mode, target: &Target, values: &Values, log: &mut (dyn Write + Send)) -> Result<(), String> {
    let mut input = machine_ssh::assignments(mode, target, values)
        .map_err(|error| error.to_string())?
        .into_bytes();
    input.extend_from_slice(machine_ssh::SCRIPT.as_bytes());
    let run = machine_ssh::run_here(&input, MACHINE_STEP_TIMEOUT)
        .await
        .map_err(|error| error.to_string())?;
    for line in &run.lines {
        say(log, &format!("{}: {line}", mode.as_str()));
    }
    if run.status == Some(0) && !run.cut && run.lines.last().is_some_and(|line| line == "end ok") {
        return Ok(());
    }
    Err(run
        .lines
        .iter()
        .rev()
        .find_map(|line| line.strip_prefix("fail "))
        .map(str::to_string)
        .unwrap_or_else(|| format!("the script ended with {:?}", run.status)))
}

/// `bastion chat list` of this root, by this same program.
async fn turns_now(paths: &Paths) -> Result<usize, String> {
    let me = std::env::current_exe().map_err(|error| format!("this program's path: {error}"))?;
    let root = paths.root().to_string_lossy();
    let run = tools::run(&me, &["--root", &root, "chat", "list"], paths.root(), &[], TOOL_TIMEOUT)
        .await
        .map_err(|error| format!("`bastion chat list` did not run: {}", error.message))?;
    if !run.success() {
        return Err(format!("`bastion chat list` failed: {}", run.stderr.trim()));
    }
    Ok(running_turns(&run.stdout))
}

fn record_file(paths: &Paths) -> PathBuf {
    paths.state().join("update.json")
}

async fn read_record(paths: &Paths) -> Option<Record> {
    let raw = tokio::fs::read(record_file(paths)).await.ok()?;
    match serde_json::from_slice(&raw) {
        Ok(record) => Some(record),
        Err(error) => {
            tracing::warn!(%error, "state/update.json is not a record: it is left out");
            None
        }
    }
}

/// A new file beside the record, then renamed over it: a reader never sees half.
async fn write_record(paths: &Paths, record: &Record) -> Result<(), String> {
    let file = record_file(paths);
    let fresh = file.with_extension("json.new");
    let text = serde_json::to_vec_pretty(record).map_err(|error| error.to_string())?;
    tokio::fs::write(&fresh, text).await.map_err(|error| error.to_string())?;
    tokio::fs::rename(&fresh, &file).await.map_err(|error| error.to_string())
}

async fn remove_folder(folder: &Path) -> Result<(), String> {
    match tokio::fs::remove_dir_all(folder).await {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(format!("{} could not be removed: {error}", folder.display())),
    }
}

async fn make_private_folder(folder: &Path) -> Result<(), String> {
    let mut builder = tokio::fs::DirBuilder::new();
    builder.mode(0o700).recursive(true);
    builder
        .create(folder)
        .await
        .map_err(|error| format!("{} could not be made: {error}", folder.display()))
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|since| since.as_millis() as u64)
        .unwrap_or(0)
}

/// One line for people, after the time in UTC seconds.
fn say(log: &mut (dyn Write + Send), line: &str) {
    let seconds = now_ms() / 1000;
    if let Err(error) = writeln!(log, "{seconds} bastion update: {line}") {
        tracing::warn!(%error, "a line of `bastion update` was not written");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e2401_release_number() {
        assert_eq!(release_number("v14"), Some(14));
        assert_eq!(release_number("v1"), Some(1));
        assert_eq!(release_number("14"), None);
        assert_eq!(release_number("v"), None);
        assert_eq!(release_number("v1.2"), None);
        assert_eq!(release_number("v-3"), None);
        assert_eq!(release_number("v99999999999"), None);
    }

    #[test]
    fn e2401_archive_name() {
        assert_eq!(archive_name(7, "macos", "arm64"), "bastion-engine-7-macos-arm64.tar.gz");
    }

    #[test]
    fn e2401_sha_of_text() {
        let sha = "A".repeat(64);
        assert_eq!(
            sha_of_text(&format!("{sha}  bastion-engine-1-macos-arm64.tar.gz\n")),
            Some("a".repeat(64))
        );
        assert_eq!(sha_of_text(&"a".repeat(63)), None);
        assert_eq!(sha_of_text(&"g".repeat(64)), None);
        assert_eq!(sha_of_text(""), None);
    }

    #[test]
    fn e2401_label_suffix() {
        assert_eq!(label_suffix("com.marclamy.bastion.engine"), Some(String::new()));
        assert_eq!(label_suffix("com.marclamy.bastion.engine.test"), Some("test".into()));
        assert_eq!(label_suffix("com.marclamy.bastion.engine."), None);
        assert_eq!(label_suffix("com.marclamy.bastion.engine.Te"), None);
        assert_eq!(label_suffix("com.marclamy.bastion.keeper"), None);
        assert_eq!(label_suffix("com.marclamy.bastion.engineer"), None);
    }

    #[test]
    fn e2401_running_turns() {
        let list = "c1  running  a\nc2  idle  b\nc3  starting  c\n\nc4 failed\n";
        assert_eq!(running_turns(list), 2);
        assert_eq!(running_turns(""), 0);
    }

    #[test]
    fn e2401_decide() {
        let failed = Record {
            version: 9,
            ok: false,
            at_ms: 1,
            text: "x".into(),
        };
        let worked = Record {
            ok: true,
            ..failed.clone()
        };
        assert_eq!(decide(9, 9, None, false), Decision::UpToDate);
        assert_eq!(decide(10, 9, None, true), Decision::UpToDate);
        assert_eq!(decide(0, 9, None, false), Decision::DevBuild);
        assert_eq!(decide(0, 9, None, true), Decision::Install);
        assert_eq!(decide(8, 9, Some(&failed), false), Decision::FailedBefore);
        assert_eq!(decide(8, 9, Some(&failed), true), Decision::Install);
        assert_eq!(decide(8, 9, Some(&worked), false), Decision::Install);
        assert_eq!(decide(8, 10, Some(&failed), false), Decision::Install);
    }

    #[tokio::test]
    async fn e2401_unpacked_holds_the_two_programs_only() {
        let dir = tempfile::tempdir().unwrap();
        for name in ["bastiond", "bastion"] {
            std::fs::write(dir.path().join(name), b"x").unwrap();
        }
        assert!(check_unpacked(dir.path()).await.is_ok());
        std::os::unix::fs::symlink("/etc/passwd", dir.path().join("extra")).unwrap();
        assert!(check_unpacked(dir.path()).await.is_err());
        std::fs::remove_file(dir.path().join("extra")).unwrap();
        std::fs::remove_file(dir.path().join("bastion")).unwrap();
        std::os::unix::fs::symlink("/bin/sh", dir.path().join("bastion")).unwrap();
        assert!(check_unpacked(dir.path()).await.is_err());
    }

    #[tokio::test]
    async fn e2401_lock_is_one_at_a_time() {
        let dir = tempfile::tempdir().unwrap();
        let lock = dir.path().join("tmp").join("update.lock");
        assert!(take_lock(&lock).await.is_ok());
        assert!(take_lock(&lock).await.is_err());
    }

    #[tokio::test]
    async fn bug_a_download_that_did_not_arrive_is_not_recorded() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::new(dir.path().to_path_buf());
        let release = Latest {
            tag_name: "v9".into(),
            assets: Vec::new(),
        };
        let failure = fetch(&paths, &release, 9, &dir.path().join("update-9")).await.unwrap_err();
        assert!(!failure.record && !failure.retry);
        assert!(Failure::kept("x".into()).record);
    }

    #[tokio::test]
    async fn e2401_sha256_of_a_file() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("f");
        std::fs::write(&file, b"abc").unwrap();
        assert_eq!(
            sha256_of(&file).await.unwrap(),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }
}
