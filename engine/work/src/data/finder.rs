//! Card E1301. The finder (CONTRACTS-13.md section 2): one walk of the
//! folder of a workspace, its env files, its `supabase/config.toml` files and
//! its SQLite files, and the connections they name, merged and tagged.
//!
//! It reads files only, and never opens a network connection. It is not
//! async: `mod.rs` runs it off the runtime (`spawn_blocking`).
//!
//! **Secrets.** A `Connection` keeps the password of its address, and stays
//! in the engine's memory (3.2). What leaves is `Found::answer` (2.7). The
//! log names a file's path and a key's name, never a value.

use std::collections::HashMap;
use std::io::Read;
use std::path::Path;

use pitwall_core::EngineError;
use pitwall_core::limits::{DATA_CONNECTIONS_MAX, DATA_ENV_FILES_MAX, DATA_SQLITE_FILES_MAX, FILE_LIST_MAX, FILE_READ_MAX_BYTES};
use pitwall_protocol::pb;
use pitwall_store::ProjectRow;
use tracing::warn;

use super::address::{self, PgUrl};
use super::env_file::EnvFile;
use crate::files;

/// The first 16 bytes of every SQLite file (2.1 rule 3).
const SQLITE_HEADER: &[u8; 16] = b"SQLite format 3\0";

/// One database that the finder found, with its secrets. Never logged.
#[derive(Debug, Clone)]
pub(crate) struct Connection {
    /// 2.7: the same database gets the same ID in every run.
    pub(crate) connection_id: String,
    /// The database's name; for SQLite, the file's name.
    pub(crate) name: String,
    /// The address that leaves the engine (2.7), with no password.
    pub(crate) address: String,
    pub(crate) tag: pb::DataTag,
    /// Every file and key where it was found, in walk order.
    pub(crate) sources: Vec<pb::DataSource>,
    pub(crate) kind: Kind,
}

/// What a driver opens.
#[derive(Debug, Clone)]
pub(crate) enum Kind {
    /// The address of the first source (of the direct source, 2.4 rule 2),
    /// with its password.
    Postgres(PgUrl),
    /// The file, relative to the folder of the workspace.
    Sqlite(String),
}

impl Connection {
    /// What leaves the engine (2.7): never a password, a query string or any
    /// other value of an env file.
    fn to_pb(&self) -> pb::DataConnection {
        pb::DataConnection {
            connection_id: self.connection_id.clone(),
            kind: match self.kind {
                Kind::Postgres(_) => pb::DataKind::Postgres,
                Kind::Sqlite(_) => pb::DataKind::Sqlite,
            } as i32,
            name: self.name.clone(),
            address: self.address.clone(),
            tag: self.tag as i32,
            sources: self.sources.clone(),
        }
    }
}

/// What one run of the finder found.
pub struct Found {
    /// Postgres connections in the walk order of their first source, then
    /// SQLite files in path order; at most `DATA_CONNECTIONS_MAX`.
    pub(crate) connections: Vec<Connection>,
    /// It found more than `DATA_CONNECTIONS_MAX`.
    pub cut: bool,
}

impl Found {
    /// The answer of `list_data_connections` (3.2), as it leaves the engine
    /// (2.7).
    pub fn answer(&self) -> pb::DataConnectionList {
        pb::DataConnectionList {
            connections: self.connections.iter().map(Connection::to_pb).collect(),
            cut: self.cut,
        }
    }
}

/// The limits of one run. The finder uses those of `limits.rs`; a test
/// passes small ones.
#[derive(Debug, Clone, Copy)]
struct Caps {
    walk: usize,
    env_files: usize,
    sqlite_files: usize,
    connections: usize,
}

const CAPS: Caps = Caps {
    walk: FILE_LIST_MAX,
    env_files: DATA_ENV_FILES_MAX,
    sqlite_files: DATA_SQLITE_FILES_MAX,
    connections: DATA_CONNECTIONS_MAX,
};

/// The finder (2.1 to 2.6) on `folder`, the folder of a workspace of
/// `project`. Blocking: it walks and reads the disk.
///
/// 1. One walk with the rules of `walk_folder` (links not followed; `.git`,
///    `REBUILD_FOLDERS` and the project's `rebuildable` not entered), at
///    most `FILE_LIST_MAX` files, in the byte order of the paths.
/// 2. The env files (at most `DATA_ENV_FILES_MAX` read), every
///    `supabase/config.toml`, and the SQLite files (at most
///    `DATA_SQLITE_FILES_MAX` kept), each opened with the rules of
///    `read_file`. A file that cannot be read, or one above
///    `FILE_READ_MAX_BYTES`, is skipped, and the log has its path.
/// 3. The Postgres connections of 2.3, merged by 2.4; the SQLite files of
///    2.5; each tagged by 2.6 and named by 2.7.
pub fn find(folder: &Path, project: &ProjectRow) -> Found {
    find_within(folder, project, CAPS)
}

fn find_within(folder: &Path, project: &ProjectRow, caps: Caps) -> Found {
    let mut items = Vec::new();
    let (mut skipped, mut walk_cut) = (0, false);
    files::walk_folder(folder, b"", project, &mut items, &mut skipped, &mut walk_cut, caps.walk);
    if walk_cut {
        warn!(limit = caps.walk, "the finder walked only the first files of the workspace");
    }
    let mut paths: Vec<String> = items.into_iter().filter_map(|item| String::from_utf8(item.path).ok()).collect();
    paths.sort();

    let mut candidates = Vec::new();
    let mut sqlite_files = Vec::new();
    let mut env_files = 0;
    // Each folder's `.env`, read once, for the `${NAME}` of every `.env.*`
    // of that folder (2.2 rule 5). It comes before them in byte order.
    let mut dot_envs: HashMap<&str, EnvFile> = HashMap::new();
    for (order, path) in paths.iter().enumerate() {
        let (folder_part, name) = path.rsplit_once('/').unwrap_or(("", path));
        if is_env_file(name) {
            if env_files >= caps.env_files {
                warn!(path, limit = caps.env_files, "the finder reads no more env files, skipped");
                continue;
            }
            let Some(bytes) = read_small(folder, project, path) else {
                continue;
            };
            env_files += 1;
            let beside = if name == ".env" { None } else { dot_envs.get(folder_part) };
            let file = EnvFile::read(&bytes, beside);
            candidates.extend(postgres_of(path, order, file.values()));
            if name == ".env" {
                dot_envs.insert(folder_part, file);
            }
        } else if path == "supabase/config.toml" || path.ends_with("/supabase/config.toml") {
            if let Some(bytes) = read_small(folder, project, path) {
                candidates.extend(local_supabase(path, order, &bytes));
            }
        } else if is_sqlite_name(name) {
            if sqlite_files.len() >= caps.sqlite_files {
                warn!(path, limit = caps.sqlite_files, "the finder keeps no more SQLite files, skipped");
                continue;
            }
            if is_sqlite_file(folder, project, path) {
                sqlite_files.push(path.clone());
            }
        }
    }

    let mut connections: Vec<Connection> = merge(candidates).into_iter().map(Group::connection).collect();
    connections.extend(sqlite_files.into_iter().map(sqlite_connection));
    let cut = connections.len() > caps.connections;
    connections.truncate(caps.connections);
    Found { connections, cut }
}

/// 2.1 rule 1: `.env`, or a name that starts with `.env.`, but not one that
/// ends in `.example`, `.sample`, `.template` or `.dist`.
fn is_env_file(name: &str) -> bool {
    (name == ".env" || name.starts_with(".env.")) && ![".example", ".sample", ".template", ".dist"].iter().any(|end| name.ends_with(end))
}

/// 2.1 rule 3, by the name: `.db`, `.sqlite`, `.sqlite3` or `.db3`, with no
/// regard to case.
fn is_sqlite_name(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    [".db", ".sqlite", ".sqlite3", ".db3"].iter().any(|end| lower.ends_with(end))
}

/// A plain file of the walk at `path`, opened with the rules of `read_file`
/// (CONTRACTS-6.md 3.1: the path rule, `O_NOFOLLOW`, the inode check).
fn open(folder: &Path, project: &ProjectRow, path: &str) -> Result<Option<(std::fs::File, u64)>, EngineError> {
    let place = files::resolve(folder, project, path)?;
    let seen = std::fs::symlink_metadata(&place).map_err(|error| EngineError::internal("a file of the finder", error))?;
    if !seen.file_type().is_file() {
        return Ok(None);
    }
    let length = seen.len();
    Ok(Some((files::open_checked(&place, &seen)?, length)))
}

/// The bytes of a file to read whole: `None`, with the path in the log, when
/// it cannot be read or is above `FILE_READ_MAX_BYTES` (2.1).
fn read_small(folder: &Path, project: &ProjectRow, path: &str) -> Option<Vec<u8>> {
    let too_big = || {
        warn!(
            path,
            limit = FILE_READ_MAX_BYTES,
            "a file of the finder is above the read limit, skipped"
        )
    };
    let file = match open(folder, project, path) {
        Ok(Some((_, length))) if length > FILE_READ_MAX_BYTES => {
            too_big();
            return None;
        }
        Ok(Some((file, _))) => file,
        Ok(None) => return None,
        Err(error) => {
            warn!(path, %error, "a file of the finder could not be opened, skipped");
            return None;
        }
    };
    let mut bytes = Vec::new();
    if let Err(error) = file.take(FILE_READ_MAX_BYTES + 1).read_to_end(&mut bytes) {
        warn!(path, %error, "a file of the finder could not be read, skipped");
        return None;
    }
    if bytes.len() as u64 > FILE_READ_MAX_BYTES {
        too_big();
        return None;
    }
    Some(bytes)
}

/// 2.1 rule 3: the first 16 bytes are `SQLite format 3` and a NUL.
fn is_sqlite_file(folder: &Path, project: &ProjectRow, path: &str) -> bool {
    let mut file = match open(folder, project, path) {
        Ok(Some((file, _))) => file,
        Ok(None) => return false,
        Err(error) => {
            warn!(path, %error, "a file of the finder could not be opened, skipped");
            return false;
        }
    };
    let mut head = [0u8; 16];
    match file.read_exact(&mut head) {
        Ok(()) => &head == SQLITE_HEADER,
        Err(error) if error.kind() == std::io::ErrorKind::UnexpectedEof => false,
        Err(error) => {
            warn!(path, %error, "a file of the finder could not be read, skipped");
            false
        }
    }
}

/// Where a source is in the walk: the file's place, then the key's place in
/// the file.
type Order = (usize, usize);

/// One Postgres address of one source, before the merge.
struct Candidate {
    url: PgUrl,
    order: Order,
    source: pb::DataSource,
}

fn source(path: &str, key: &str) -> pb::DataSource {
    pb::DataSource {
        path: path.to_string(),
        key: key.to_string(),
    }
}

/// The Postgres connections of one env file (2.3 rules 1 and 2), in the
/// order of its keys.
fn postgres_of(path: &str, order: usize, values: &[(String, String)]) -> Vec<Candidate> {
    let mut found = Vec::new();
    let value_of = |name: &str| values.iter().find(|(key, _)| key == name).map_or("", |(_, value)| value.as_str());
    for (index, (key, value)) in values.iter().enumerate() {
        let read = if address::is_postgres_url(value) {
            address::parse(value)
        } else if key == "PGHOST" {
            address::from_libpq(
                value,
                value_of("PGPORT"),
                value_of("PGUSER"),
                value_of("PGPASSWORD"),
                value_of("PGDATABASE"),
                value_of("PGSSLMODE"),
            )
        } else {
            continue;
        };
        match read {
            Ok(url) => found.push(Candidate {
                url,
                order: (order, index),
                source: source(path, key),
            }),
            Err(error) => warn!(path, key = key.as_str(), %error, "a postgres address was skipped"),
        }
    }
    found
}

/// 2.3 rule 3: the local Supabase of a `supabase/config.toml`, at the
/// `port` of its `[db]` table (54322 when the table or the key is missing),
/// with the fixed login of every local Supabase.
fn local_supabase(path: &str, order: usize, bytes: &[u8]) -> Option<Candidate> {
    let text = String::from_utf8_lossy(bytes);
    let mut table = String::new();
    let mut port = "54322".to_string();
    for line in text.lines() {
        let line = line.trim();
        if let Some(inside) = line.strip_prefix('[') {
            table = inside.split(']').next().unwrap_or_default().trim().to_string();
        } else if table == "db"
            && let Some(digits) = port_line(line)
        {
            port = digits.to_string();
        }
    }
    match address::parse(&format!("postgres://postgres:postgres@127.0.0.1:{port}/postgres")) {
        Ok(url) => Some(Candidate {
            url,
            order: (order, 0),
            source: source(path, ""),
        }),
        Err(error) => {
            warn!(path, %error, "the local Supabase of a config.toml was skipped");
            None
        }
    }
}

/// The digits of a line `port = <digits>`, which may end in a comment.
fn port_line(line: &str) -> Option<&str> {
    let value = line.strip_prefix("port")?.trim_start().strip_prefix('=')?.trim_start();
    let digits = value.bytes().take_while(u8::is_ascii_digit).count();
    let rest = value[digits..].trim_start();
    (digits > 0 && (rest.is_empty() || rest.starts_with('#'))).then(|| &value[..digits])
}

/// One connection of the merge: its address and its sources.
struct Group {
    url: PgUrl,
    sources: Vec<(Order, pb::DataSource)>,
}

impl Group {
    fn connection(self) -> Connection {
        let sources: Vec<pb::DataSource> = self.sources.into_iter().map(|(_, source)| source).collect();
        Connection {
            connection_id: self.url.connection_id(),
            name: self.url.database.clone(),
            address: self.url.shown(),
            tag: tag_of(&sources, self.url.is_local()),
            sources,
            kind: Kind::Postgres(self.url),
        }
    }
}

/// The merge of 2.4. `candidates` come in walk order.
///
/// 1. The same host (lower case), port, database and user are one; its
///    address is the first source's, so its password too.
/// 2. A pooled address joins the direct address of the same database when
///    both were found, and the direct one is kept: Neon (the host's first
///    label ends in `-pooler`) and Supabase (user `<user>.<ref>` at a host
///    that ends in `.pooler.supabase.com`, and user `<user>` at
///    `db.<ref>.supabase.co`).
///
/// Then each connection's sources are in walk order, and the connections in
/// the walk order of their first source.
fn merge(candidates: Vec<Candidate>) -> Vec<Group> {
    let mut groups: Vec<Option<Group>> = Vec::new();
    let mut by_key: HashMap<(String, u16, String, String), usize> = HashMap::new();
    for candidate in candidates {
        let key = (
            candidate.url.host_key(),
            candidate.url.port,
            candidate.url.database.clone(),
            candidate.url.user.clone(),
        );
        match by_key.get(&key).and_then(|&at| groups[at].as_mut()) {
            Some(group) => group.sources.push((candidate.order, candidate.source)),
            None => {
                by_key.insert(key, groups.len());
                groups.push(Some(Group {
                    url: candidate.url,
                    sources: vec![(candidate.order, candidate.source)],
                }));
            }
        }
    }
    for pooled in 0..groups.len() {
        let Some(direct) = groups[pooled].as_ref().and_then(|group| direct_of(&group.url)) else {
            continue;
        };
        let found = groups
            .iter()
            .position(|group| group.as_ref().is_some_and(|group| direct.is(&group.url)));
        if let Some(at) = found
            && at != pooled
            && let Some(moved) = groups[pooled].take()
            && let Some(kept) = groups[at].as_mut()
        {
            kept.sources.extend(moved.sources);
        }
    }
    let mut groups: Vec<Group> = groups.into_iter().flatten().collect();
    for group in &mut groups {
        group.sources.sort_by_key(|(order, _)| *order);
    }
    groups.sort_by_key(|group| group.sources.first().map(|(order, _)| *order));
    groups
}

/// The direct address that a pooled one belongs to (2.4 rule 2).
struct Direct {
    host: String,
    /// Neon keeps the port; Supabase's pooler has its own.
    port: Option<u16>,
    database: String,
    user: String,
}

impl Direct {
    fn is(&self, url: &PgUrl) -> bool {
        url.host_key() == self.host
            && self.port.is_none_or(|port| port == url.port)
            && url.database == self.database
            && url.user == self.user
    }
}

fn direct_of(url: &PgUrl) -> Option<Direct> {
    let address::PgHost::Tcp(_) = &url.host else {
        return None;
    };
    let host = url.host_key();
    if let Some(pooler) = host.strip_suffix(".pooler.supabase.com")
        && !pooler.is_empty()
    {
        let (user, reference) = url.user.rsplit_once('.')?;
        if user.is_empty() || reference.is_empty() {
            return None;
        }
        return Some(Direct {
            host: format!("db.{}.supabase.co", reference.to_lowercase()),
            port: None,
            database: url.database.clone(),
            user: user.to_string(),
        });
    }
    let (first, rest) = host.split_once('.')?;
    let base = first.strip_suffix("-pooler").filter(|base| !base.is_empty())?;
    Some(Direct {
        host: format!("{base}.{rest}"),
        port: Some(url.port),
        database: url.database.clone(),
        user: url.user.clone(),
    })
}

/// 2.5: a SQLite file is one connection; its address is its path.
fn sqlite_connection(path: String) -> Connection {
    let sources = vec![source(&path, "")];
    Connection {
        connection_id: address::sqlite_id(&path),
        name: path.rsplit('/').next().unwrap_or_default().to_string(),
        address: path.clone(),
        tag: tag_of(&sources, true),
        sources,
        kind: Kind::Sqlite(path),
    }
}

/// 2.6: `PRODUCTION` when the path or the key of a source holds `prod`, with
/// no regard to case; else `LOCAL` for a local host and every SQLite file;
/// else `REMOTE`.
fn tag_of(sources: &[pb::DataSource], local: bool) -> pb::DataTag {
    let prod = |text: &str| text.to_ascii_lowercase().contains("prod");
    if sources.iter().any(|source| prod(&source.path) || prod(&source.key)) {
        pb::DataTag::Production
    } else if local {
        pb::DataTag::Local
    } else {
        pb::DataTag::Remote
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn project(main: &Path) -> ProjectRow {
        ProjectRow {
            project_id: "22222222-2222-4222-8222-222222222222".into(),
            name: "app".into(),
            organization_id: "00000000-0000-4000-8000-000000000001".into(),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: main.to_string_lossy().into_owned(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 1,
        }
    }

    fn write(path: &Path, text: &str) {
        std::fs::create_dir_all(path.parent().expect("a parent")).expect("folders");
        std::fs::write(path, text).expect("write");
    }

    fn folder() -> (tempfile::TempDir, std::path::PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        (dir, top)
    }

    fn caps() -> Caps {
        Caps {
            walk: 1_000,
            env_files: 10,
            sqlite_files: 10,
            connections: 10,
        }
    }

    fn addresses(found: &Found) -> Vec<String> {
        found.connections.iter().map(|c| c.address.clone()).collect()
    }

    #[test]
    fn e1301_unit_more_connections_than_the_cap_set_cut() {
        let (_dir, top) = folder();
        write(&top.join(".env"), "A=postgres://a@h1/d\nB=postgres://b@h2/d\nC=postgres://c@h3/d\n");
        let three = find_within(&top, &project(&top), caps());
        assert_eq!(three.connections.len(), 3);
        assert!(!three.cut);
        let two = find_within(&top, &project(&top), Caps { connections: 2, ..caps() });
        assert_eq!(addresses(&two), ["postgres://a@h1:5432/d", "postgres://b@h2:5432/d"]);
        assert!(two.cut);
        assert!(two.answer().cut);
        let exact = find_within(&top, &project(&top), Caps { connections: 3, ..caps() });
        assert!(!exact.cut);
    }

    #[test]
    fn e1301_unit_the_env_files_and_the_sqlite_files_stop_at_their_caps() {
        let (_dir, top) = folder();
        write(&top.join(".env"), "A=postgres://a@h1/d\n");
        write(&top.join(".env.local"), "B=postgres://b@h2/d\n");
        write(&top.join("z/.env"), "C=postgres://c@h3/d\n");
        for name in ["a.db", "b.db", "c.db"] {
            let mut bytes = SQLITE_HEADER.to_vec();
            bytes.extend_from_slice(&[0; 84]);
            std::fs::write(top.join(name), bytes).expect("write");
        }
        let found = find_within(
            &top,
            &project(&top),
            Caps {
                env_files: 2,
                sqlite_files: 2,
                ..caps()
            },
        );
        assert_eq!(
            addresses(&found),
            ["postgres://a@h1:5432/d", "postgres://b@h2:5432/d", "a.db", "b.db"]
        );
        // The walk stops at its cap too.
        let walked = find_within(&top, &project(&top), Caps { walk: 1, ..caps() });
        assert_eq!(walked.connections.len(), 1, "{:?}", addresses(&walked));
    }

    #[test]
    fn e1301_unit_a_folders_dot_env_is_read_once_for_all_its_env_files() {
        let (_dir, top) = folder();
        write(&top.join(".env"), "HOST=db.example.com\n");
        for index in 0..50 {
            write(
                &top.join(format!(".env.{index:02}")),
                &format!("URL=postgres://u{index:02}@${{HOST}}/d\n"),
            );
        }
        // Another folder's `.env` is read once too, and its names stay there.
        write(&top.join("api/.env"), "HOST=api.example.com\n");
        write(&top.join("api/.env.local"), "URL=postgres://api@${HOST}/d\n");
        super::super::env_file::READS.with(|reads| reads.set(0));
        let caps = Caps {
            env_files: 60,
            connections: 60,
            ..caps()
        };
        let found = find_within(&top, &project(&top), caps);
        // 53 files, each read once: `.env` is not read again for each of
        // its 50 others (that was 103 reads).
        assert_eq!(super::super::env_file::READS.with(std::cell::Cell::get), 53);
        let found = found.answer();
        assert_eq!(found.connections.len(), 51, "{:?}", addresses_of(&found));
        // `.env.*` comes before `api/` in byte order.
        assert_eq!(found.connections[50].address, "postgres://api@api.example.com:5432/d");
        assert!(
            found.connections[..50]
                .iter()
                .all(|c| c.address.ends_with("@db.example.com:5432/d"))
        );
    }

    fn addresses_of(list: &pb::DataConnectionList) -> Vec<&str> {
        list.connections.iter().map(|c| c.address.as_str()).collect()
    }

    #[test]
    fn e1301_unit_the_port_of_a_supabase_config() {
        assert_eq!(port_line("port = 54329"), Some("54329"));
        assert_eq!(port_line("port=1 # the db"), Some("1"));
        assert_eq!(port_line("port = \"1\""), None);
        assert_eq!(port_line("port = 12x"), None);
        assert_eq!(port_line("ports = 1"), None);
        let url = |text: &str| local_supabase("supabase/config.toml", 0, text.as_bytes()).map(|c| c.url.port);
        assert_eq!(
            url("[api]\nport = 1\n[db]\n# the database\nport = 5\n[db.pooler]\nport = 6\n"),
            Some(5)
        );
        assert_eq!(url("[db]\nmajor_version = 15\n"), Some(54322));
        assert_eq!(url("project_id = \"x\"\n[api]\nport = 54321\n"), Some(54322));
        assert_eq!(url("[db]\nport = 99999\n"), None);
    }

    #[test]
    fn e1301_unit_the_direct_address_of_a_pooled_one() {
        let direct = |value: &str| direct_of(&address::parse(value).expect("reads")).map(|d| (d.host, d.port, d.user));
        assert_eq!(
            direct("postgres://u:p@ep-cool-1-pooler.us-east-2.aws.neon.tech/db"),
            Some(("ep-cool-1.us-east-2.aws.neon.tech".into(), Some(5432), "u".into()))
        );
        assert_eq!(
            direct("postgres://postgres.abcdef:p@aws-0-eu-central-1.pooler.supabase.com:6543/postgres"),
            Some(("db.abcdef.supabase.co".into(), None, "postgres".into()))
        );
        assert_eq!(direct("postgres://u@ep-cool-1.us-east-2.aws.neon.tech/db"), None);
        assert_eq!(direct("postgres://plain@aws-0-eu-central-1.pooler.supabase.com/postgres"), None);
        assert_eq!(direct("postgres://u@-pooler.x/db"), None);
        assert_eq!(direct("postgres://u@/d?host=/tmp/x-pooler.y"), None);
    }
}
