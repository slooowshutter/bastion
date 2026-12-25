//! The store of the engine: one SQLite database (CONTRACTS-2.md section 2).
//!
//! This file is the lead's: it opens the database and runs the migrations.
//! Each table has its own file, written by one card: `orgs.rs` (E15),
//! `projects.rs` (E16), `workspaces.rs` (E17), `terminals.rs` (E18) and
//! `usage.rs` (E35), `usage_query.rs` (E47), `agents.rs` (E56), `tools.rs`
//! (E401), `subagents.rs` (E402), `push.rs` (E707b), `ideas.rs` and
//! `feedback.rs` (E1001), `talks.rs` and `voice_settings.rs` (E1101), the
//! photos of `ideas.rs` (E1501), `chief.rs` (S3001). `chats.rs` is the lead's
//! (CONTRACTS-3.md section 9), and so is `schema_migrations.rs`, the record
//! of the migrations (E1902, CONTRACTS-2.md 2.1).
//!
//! A `Store` is one connection. It is not async: every call is a short
//! blocking call, and its caller decides on which thread it runs. That is the
//! exception to rule 9 of AGENTS.md for this crate. No time is read here: a
//! caller passes `now_ms`.

use std::path::Path;

use bastion_core::EngineError;
use bastion_protocol::pb::ErrorCode;
use rusqlite::Connection;

pub mod agents;
// Part 12 (CONTRACTS-12.md 9.6): the table `agent_approval_mode`, card E1203.
pub mod approval_modes;
// Part 18 (CONTRACTS-18.md section 9): the table `ask`, card E1802.
pub mod asks;
mod backup;
// Part 12 (CONTRACTS-12.md 4.1): the table `chat_start`, card E1201.
pub mod chat_start;
pub mod chats;
// Part 30 (CONTRACTS-30.md 2.4): the tables of Chief, card S3001.
pub mod chief;
mod chief_work;
// Part 10 (CONTRACTS-10.md 2.1): the tables `idea` and `feedback`, card E1001.
pub mod feedback;
pub mod ideas;
// Part 12 (CONTRACTS-12.md 10.2): the table `log_setting`, card E1204.
pub mod log_settings;
// Part 8 (CONTRACTS-8.md 10.1): the table `move`, card E806a.
pub mod moves;
pub mod orgs;
// Part 26 (CONTRACTS-26.md section 5): Phone Bridge table.
pub mod phones;
pub mod projects;
// Part 32 (CONTRACTS-32.md section 11): the icon of a project.
pub mod project_icons;
pub mod push;
mod saved_artifacts;
// To-do 13 (CONTRACTS-2.md 2.1): the record of the migrations, card E1902.
mod schema_migrations;
// Part 12 (CONTRACTS-12.md 9.4): the table `agent_server_choice`, card E1202.
pub mod server_choices;
pub mod subagents;
// Part 11 (CONTRACTS-11.md 2.1): the talks and the voice settings, card E1101.
pub mod talks;
pub mod terminals;
// Part 17 (CONTRACTS-17.md 7.5): the table `test_answer`, card E1712.
pub mod test_answers;
pub mod tools;
pub mod usage;
pub mod usage_query;
pub mod voice_settings;
// CONTRACTS-2.md 6.8: the owner's groups of workspaces.
pub mod workspace_groups;
pub mod workspaces;
// Part 18 (CONTRACTS-18.md section 9): the posts of X, card E1801.
pub mod x_posts;

pub use chat_start::ChatStartRow;
pub use chats::{ChatPromptRow, ChatRow, ChatTurnRow, CheckpointRow};
pub use moves::{MoveRow, MoveRowState, MoveSide};
pub use orgs::GitLoginRow;
pub use phones::PhoneBridgeRow;
pub use projects::ProjectRow;
pub use push::PushTargetRow;
pub use subagents::{DeviceToolRow, SubAgentRow};
pub use talks::PartToSummarize;
pub use terminals::TerminalRow;
pub use tools::{McpServerRow, McpToolRow, ToolStateRow};
pub use usage::{LimitSampleRow, ToolCallRow, UsageRows, UsageTurnRow};
pub use workspaces::IntentRow;

/// The migration files, in their order. The number of a file is its place
/// here, from 1. A file that ran once is never changed.
const MIGRATIONS: [&str; 23] = [
    include_str!("../../migrations/0001_part2.sql"),
    include_str!("../../migrations/0002_part3.sql"),
    include_str!("../../migrations/0003_part6.sql"),
    include_str!("../../migrations/0004_part5.sql"),
    // In the order of the merges, not of the file numbers (CONTRACTS-4.md 4.1).
    include_str!("../../migrations/0005_part4.sql"),
    // Part 7 (CONTRACTS-7.md 12.2): the push rows.
    include_str!("../../migrations/0007_part7.sql"),
    // Part 8 (CONTRACTS-8.md 10.1): the moves. After 0007: its place, not
    // its number, is its version.
    include_str!("../../migrations/0006_part8.sql"),
    // Part 10 (CONTRACTS-10.md 2.1): the ideas and the feedback.
    include_str!("../../migrations/0008_part10.sql"),
    // Part 11 (CONTRACTS-11.md 2.1): the talks and the voice settings.
    include_str!("../../migrations/0009_part11.sql"),
    // Part 15 (CONTRACTS-15.md 2.1): ideas that change, their link and
    // their photos. Merged before part 12, so 0014 runs before 0010 to 0013.
    include_str!("../../migrations/0014_part15.sql"),
    // Part 12 (CONTRACTS-12.md 4.1, 9.4, 9.6, 10.2), merged after part 15:
    // the starts of the chats, the servers turned off in Bastion, the
    // approval modes, the logs.
    include_str!("../../migrations/0010_part12.sql"),
    include_str!("../../migrations/0011_part12_servers.sql"),
    include_str!("../../migrations/0012_part12_modes.sql"),
    include_str!("../../migrations/0013_part12_logs.sql"),
    // Part 18 (CONTRACTS-18.md section 9): posts bookmarked on X, their
    // media and folders, and the asks of Build it. 0015 to 0019 are held in
    // other workspaces.
    include_str!("../../migrations/0025_part18.sql"),
    // Part 17 (CONTRACTS-17.md 7.5): the answers to the test items. It
    // merged after part 18, so it runs after it.
    include_str!("../../migrations/0021_part17.sql"),
    // To-do 23 (CONTRACTS-6.md 9.4): continue at the reset. It merged
    // after part 17, so it runs after it.
    include_str!("../../migrations/0016_continue_at_reset.sql"),
    // CONTRACTS-2.md 6.7: the title of a workspace. 0026 to 0028 are held
    // by parts 26 to 28 in other workspaces.
    include_str!("../../migrations/0029_workspace_title.sql"),
    // CONTRACTS-18.md section 11: read, and categories, on posts from X.
    include_str!("../../migrations/0030_x_marks.sql"),
    // Part 26 (CONTRACTS-26.md section 5): Phone Bridge registered phones.
    include_str!("../../migrations/0031_phone_bridge.sql"),
    // CONTRACTS-2.md 6.8: the owner's groups of workspaces. It merged after
    // part 26, so it runs after it.
    include_str!("../../migrations/0032_workspace_groups.sql"),
    // Part 30 (CONTRACTS-30.md 2.4): Chief, merged after the groups of
    // workspaces, so it runs after them. Its actions, its items, the
    // decisions it took, the plans, the level of a workspace, the project
    // of its threads and the author of a prompt.
    include_str!("../../migrations/0033_part30.sql"),
    // Part 32 (CONTRACTS-32.md section 11): the icon of a project.
    include_str!("../../migrations/0035_project_icons.sql"),
];

/// The file of each place of `MIGRATIONS`, in the same order: the row of
/// `schema_migrations` names it. A migration added to `MIGRATIONS` adds its
/// name here (the length is checked when it compiles, the text by the test
/// `e1902_each_file_name_is_the_file_of_its_place`).
const MIGRATION_FILES: [&str; MIGRATIONS.len()] = [
    "0001_part2.sql",
    "0002_part3.sql",
    "0003_part6.sql",
    "0004_part5.sql",
    "0005_part4.sql",
    "0007_part7.sql",
    "0006_part8.sql",
    "0008_part10.sql",
    "0009_part11.sql",
    "0014_part15.sql",
    "0010_part12.sql",
    "0011_part12_servers.sql",
    "0012_part12_modes.sql",
    "0013_part12_logs.sql",
    "0025_part18.sql",
    "0021_part17.sql",
    "0016_continue_at_reset.sql",
    "0029_workspace_title.sql",
    "0030_x_marks.sql",
    "0031_phone_bridge.sql",
    "0032_workspace_groups.sql",
    "0033_part30.sql",
    "0035_project_icons.sql",
];

/// The number of the file that gives a chat its capabilities (CONTRACTS-5.md
/// section 21).
const CAPABILITIES_MIGRATION: usize = 4;

/// The number of the last migration of this build.
pub const SCHEMA_VERSION: u32 = MIGRATIONS.len() as u32;

/// The name of the organization that a new store gets.
pub const FIRST_ORGANIZATION: &str = "Personal";

/// Its ID, the same on every host, so that "Personal" of the laptop and of
/// the home Mac are one organization for the app (CONTRACTS-2.md section 2).
pub const FIRST_ORGANIZATION_ID: &str = "00000000-0000-4000-8000-000000000001";

#[derive(Debug, thiserror::Error)]
pub enum StoreError {
    /// No row with that ID. The text names what was looked for.
    #[error("not found: {0}")]
    NotFound(String),
    /// A unique value (a name, an ID, a main folder) is taken.
    #[error("exists already: {0}")]
    Exists(String),
    /// The state does not allow it, for example a project with workspaces.
    #[error("{0}")]
    Refused(String),
    /// A value of the caller that the contract does not allow.
    #[error("{0}")]
    Invalid(String),
    /// No port block, or another limit of CONTRACTS-2.md section 10.
    #[error("{0}")]
    Full(String),
    /// A newer build wrote this database, and this build may not use it as
    /// it is (CONTRACTS-2.md 2.1). `why` names the first newer version that
    /// does not only add or has no record; `backups` is the sentence that
    /// names the backups beside the file.
    #[error(
        "the store has version {found}, and this build knows version {known}. A newer build wrote it, and {why}: this build does not open it. {backups}"
    )]
    Newer {
        found: u32,
        known: u32,
        why: String,
        backups: String,
    },
    /// A value in the database that the schema does not allow.
    #[error("the store holds a value that it should not: {0}")]
    Corrupt(String),
    /// The backup before a migration could not be written. The text is its path.
    #[error("the backup before the migration could not be written: {0}")]
    Backup(String),
    /// `PRAGMA integrity_check` or `PRAGMA foreign_key_check` failed after a
    /// migration. The text says what failed, and whether the backup from
    /// before the migration was put back (CONTRACTS-2.md 2.1).
    #[error("the check after the migration failed: {0}")]
    Check(String),
    #[error("the store: {0}")]
    Sql(#[from] rusqlite::Error),
}

impl From<StoreError> for EngineError {
    fn from(error: StoreError) -> EngineError {
        let code = match &error {
            StoreError::NotFound(_) => ErrorCode::NotFound,
            StoreError::Exists(_) => ErrorCode::AlreadyExists,
            StoreError::Refused(_) => ErrorCode::FailedPrecondition,
            StoreError::Invalid(_) => ErrorCode::InvalidArgument,
            StoreError::Full(_) => ErrorCode::LimitExceeded,
            StoreError::Newer { .. } | StoreError::Corrupt(_) | StoreError::Backup(_) | StoreError::Check(_) | StoreError::Sql(_) => {
                ErrorCode::Internal
            }
        };
        EngineError::new(code, error.to_string())
    }
}

pub type Result<T> = std::result::Result<T, StoreError>;

/// The store, shared by the tasks of the engine. Lock it for one call and
/// never across an `await`.
pub type SharedStore = std::sync::Arc<std::sync::Mutex<Store>>;

pub struct Store {
    conn: Connection,
}

impl Store {
    /// Opens the database at `path`, makes it when it is missing (mode 0600),
    /// runs the migrations that it does not have, and makes the first
    /// organization in a store that has none. `now_ms` is the creation time
    /// of that organization.
    ///
    /// When the file existed and its version is above 0 and below the last
    /// migration, a backup `<file name>.v<version>.bak` (mode 0600, made with
    /// `VACUUM INTO`) is written beside it before any migration runs, and
    /// only the three backups of highest version stay. A backup that fails
    /// stops the open with an error and leaves the database as it was. A new
    /// or an up-to-date database makes no backup, and neither do
    /// `open_in_memory` and `open_read_only`.
    ///
    /// The record of the migrations and a database of a newer build: see
    /// `prepare` (CONTRACTS-2.md 2.1). When the check after the migrations
    /// fails, the backup is put back in the place of the file (its `-wal`
    /// and `-shm` files go) and the open stops with `StoreError::Check`.
    pub fn open(path: &Path, now_ms: u64) -> Result<Store> {
        let fresh = !path.exists();
        let conn = Connection::open(path)?;
        if fresh {
            use std::os::unix::fs::PermissionsExt;
            // The file holds paths and names of the projects of the owner.
            std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))
                .map_err(|error| StoreError::Corrupt(format!("the mode of {} could not be set: {error}", path.display())))?;
        }
        let mut written = None;
        if !fresh {
            let found: u32 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
            if found > 0 && (found as usize) < MIGRATIONS.len() {
                written = Some((found, backup::write(&conn, path, found)?));
            }
        }
        // `prepare` owns the connection: when it fails, the file is closed.
        match Store::prepare(conn, now_ms) {
            Err(StoreError::Check(what)) => {
                let outcome = match &written {
                    None => "There was no backup to put back.".to_string(),
                    Some((found, file)) => {
                        let name = file.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
                        match backup::restore(file, path) {
                            Ok(()) => format!("The backup {name} was put back: the store has version {found} again."),
                            Err(error) => {
                                tracing::error!(backup = %file.display(), %error, "the backup could not be put back");
                                format!("The backup {name} could not be put back ({error}): it is still beside the store.")
                            }
                        }
                    }
                };
                Err(StoreError::Check(format!("{what}. {outcome}")))
            }
            other => other,
        }
    }

    /// Opens the database of an engine for a tool that may run beside that
    /// engine (`bastion chat rebuild-usage`), only when its version is
    /// `SCHEMA_VERSION`: no migration runs, and no backup is written or put
    /// back. Else `StoreError::Refused` that says both versions, and the
    /// file is not changed: a tool of another build never changes the store
    /// that an engine has open. An error when the file is missing.
    pub fn open_same_version(path: &Path) -> Result<Store> {
        let conn = Connection::open_with_flags(
            path,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_WRITE | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        conn.busy_timeout(std::time::Duration::from_secs(5))?;
        let found: u32 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        if found != SCHEMA_VERSION {
            return Err(StoreError::Refused(format!(
                "the store has version {found}, and this build knows version {SCHEMA_VERSION}: a tool of another build does not change it. Use the tool of the engine's build"
            )));
        }
        Store::prepare(conn, 0)
    }

    /// Opens a database that an engine owns, to read it: no migration runs,
    /// nothing is made, and no write is possible. For `bastion doctor` and
    /// for tests that look at the store of a running engine. An error when
    /// the file is missing.
    pub fn open_read_only(path: &Path) -> Result<Store> {
        let conn = Connection::open_with_flags(
            path,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        conn.busy_timeout(std::time::Duration::from_secs(5))?;
        Ok(Store { conn })
    }

    /// A store in memory, for tests.
    pub fn open_in_memory(now_ms: u64) -> Result<Store> {
        Store::prepare(Connection::open_in_memory()?, now_ms)
    }

    /// The pragmas, then the migrations (CONTRACTS-2.md 2.1). A database of
    /// a newer build is used as it is when every newer migration is recorded
    /// as one that only adds: nothing runs and nothing of it changes, and one
    /// line is logged. Else `StoreError::Newer`, and nothing changes either.
    /// Any other database gets the table `schema_migrations` and a row for
    /// each version that ran before it existed, then each missing migration
    /// runs in one transaction with its row and its `user_version`. After a
    /// migration, `PRAGMA integrity_check` and `PRAGMA foreign_key_check`
    /// must pass, else `StoreError::Check` with what failed.
    fn prepare(mut conn: Connection, now_ms: u64) -> Result<Store> {
        // `journal_mode` answers with a row, so it is a query.
        conn.query_row("PRAGMA journal_mode = WAL", [], |_| Ok(()))?;
        conn.execute_batch("PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;")?;
        conn.busy_timeout(std::time::Duration::from_secs(5))?;

        let found: u32 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
        let known = SCHEMA_VERSION;
        if found > known {
            schema_migrations::check_newer(&conn, found, known)?;
            tracing::warn!(
                found,
                known,
                "the store has version {found}, from a newer build. Its changes after version {known} only add: this build uses it as it is and runs no migration"
            );
            return Ok(Store { conn });
        }
        schema_migrations::prepare(&mut conn, found)?;
        for (index, (sql, file)) in MIGRATIONS.iter().zip(MIGRATION_FILES).enumerate().skip(found as usize) {
            let version = index as u32 + 1;
            // One transaction for the file, its row and its number: a crash
            // in the middle leaves the old version, never half a file.
            let tx = conn.transaction()?;
            tx.execute_batch(sql)?;
            // Rule 3 of section 21: every chat of part 3 is a chat of
            // `claude`, so it gets the capabilities of `claude` (3.6).
            if version as usize == CAPABILITIES_MIGRATION {
                tx.execute(
                    "UPDATE chat SET capabilities = ?1",
                    [chats::list_text(&chats::CLAUDE_CAPABILITIES.map(String::from))],
                )?;
            }
            schema_migrations::record(&tx, version, file, sql, bastion_core::BUILD, now_ms)?;
            tx.pragma_update(None, "user_version", version)?;
            tx.commit()?;
        }
        if found < known
            && let Some(what) = schema_migrations::check(&conn)
        {
            return Err(StoreError::Check(format!("{what} (version {found} to {known})")));
        }
        conn.execute(
            "INSERT INTO organization (organization_id, name, created_ms)
             SELECT ?1, ?2, ?3 WHERE NOT EXISTS (SELECT 1 FROM organization)",
            rusqlite::params![FIRST_ORGANIZATION_ID, FIRST_ORGANIZATION, now_ms as i64],
        )?;
        Ok(Store { conn })
    }

    /// The number of the last migration that ran.
    pub fn version(&self) -> Result<u32> {
        Ok(self.conn.query_row("PRAGMA user_version", [], |row| row.get(0))?)
    }

    /// For `bastion doctor`: `Ok` when this build can use the database as
    /// it is, that is when its version is not above `SCHEMA_VERSION`, or
    /// every newer migration is recorded as one that only adds. Else the
    /// `StoreError::Newer` with which `open` refuses it. Reads only.
    pub fn check_newer(&self) -> Result<()> {
        let found = self.version()?;
        if found <= SCHEMA_VERSION {
            return Ok(());
        }
        schema_migrations::check_newer(&self.conn, found, SCHEMA_VERSION)
    }

    /// The ID of the oldest organization. A store always has one. (The
    /// lead's, so that the tests of each table card need no other card.)
    pub fn first_organization_id(&self) -> Result<String> {
        Ok(self.conn.query_row(
            "SELECT organization_id FROM organization ORDER BY created_ms, organization_id LIMIT 1",
            [],
            |row| row.get(0),
        )?)
    }

    /// The setup command of a project that the owner approved on this host
    /// (CONTRACTS-2.md section 6.1, step 7). Empty: none.
    pub fn approved_setup(&self, project_id: &str) -> Result<String> {
        use rusqlite::OptionalExtension;
        let approved: Option<String> = self
            .conn
            .query_row("SELECT setup_approved FROM project WHERE project_id = ?1", [project_id], |row| {
                row.get(0)
            })
            .optional()?;
        approved.ok_or_else(|| StoreError::NotFound(format!("project {project_id}")))
    }

    /// Records that the owner approved this setup command.
    pub fn approve_setup(&self, project_id: &str, command: &str) -> Result<()> {
        let changed = self.conn.execute(
            "UPDATE project SET setup_approved = ?2 WHERE project_id = ?1",
            rusqlite::params![project_id, command],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("project {project_id}")));
        }
        Ok(())
    }

    /// For the table files of this crate.
    pub(crate) fn conn(&self) -> &Connection {
        &self.conn
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn p20_a_new_store_has_the_schema_and_one_organization() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        let store = Store::open(&path, 1_000).expect("open");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        assert_eq!(SCHEMA_VERSION, 23);
        let mode: String = store.conn().query_row("PRAGMA journal_mode", [], |row| row.get(0)).expect("mode");
        assert_eq!(mode, "wal");
        let (name, created): (String, i64) = store
            .conn()
            .query_row("SELECT name, created_ms FROM organization", [], |row| {
                Ok((row.get(0)?, row.get(1)?))
            })
            .expect("one organization");
        assert_eq!((name.as_str(), created), (FIRST_ORGANIZATION, 1_000));
        assert_eq!(store.first_organization_id().expect("id"), FIRST_ORGANIZATION_ID);
        assert!(bastion_protocol::ids::is_valid_id(FIRST_ORGANIZATION_ID));
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(std::fs::metadata(&path).expect("file").permissions().mode() & 0o777, 0o600);
        drop(store);

        // A second open runs no migration again and adds no organization.
        let store = Store::open(&path, 2_000).expect("open again");
        let count: i64 = store
            .conn()
            .query_row("SELECT count(*) FROM organization", [], |row| row.get(0))
            .expect("count");
        assert_eq!(count, 1);
    }

    #[test]
    fn p20_a_store_of_a_newer_build_is_refused_and_not_changed() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        drop(Store::open(&path, 1).expect("open"));
        let conn = Connection::open(&path).expect("raw");
        conn.pragma_update(None, "user_version", 99).expect("set");
        drop(conn);
        assert!(matches!(Store::open(&path, 2), Err(StoreError::Newer { found: 99, known: 23, .. })));
        let conn = Connection::open(&path).expect("raw");
        let version: u32 = conn.query_row("PRAGMA user_version", [], |row| row.get(0)).expect("version");
        assert_eq!(version, 99);
    }

    #[test]
    fn p30_a_store_of_part_2_moves_to_version_2_and_keeps_its_rows() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        // A store as a build of part 2 left it: the first file only.
        let conn = Connection::open(&path).expect("raw");
        conn.execute_batch(MIGRATIONS[0]).expect("the first file");
        conn.pragma_update(None, "user_version", 1).expect("set");
        conn.execute(
            "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5)",
            [],
        )
        .expect("a row of part 2");
        drop(conn);

        let store = Store::open(&path, 9_000).expect("open");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        let name: String = store
            .conn()
            .query_row("SELECT name FROM organization", [], |row| row.get(0))
            .expect("the one organization");
        assert_eq!(name, "Old");
        for table in [
            "chat",
            "chat_turn",
            "chat_prompt",
            "usage_turn",
            "tool_call",
            "limit_sample",
            "checkpoint",
        ] {
            let strict: i64 = store
                .conn()
                .query_row("SELECT strict FROM pragma_table_list WHERE name = ?1", [table], |row| row.get(0))
                .unwrap_or_else(|error| panic!("the table {table}: {error}"));
            assert_eq!(strict, 1, "{table} is STRICT");
        }
        drop(store);

        // A second open runs nothing again.
        let store = Store::open(&path, 9_001).expect("open again");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    }

    /// CONTRACTS-6.md 7.1: migration 0003.
    #[test]
    fn p60_a_store_of_part_3_moves_to_version_3_and_keeps_its_rows() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        // A store as a build of part 3 left it: the first two files.
        let conn = Connection::open(&path).expect("raw");
        conn.execute_batch(MIGRATIONS[0]).expect("the first file");
        conn.execute_batch(MIGRATIONS[1]).expect("the second file");
        conn.pragma_update(None, "user_version", 2).expect("set");
        conn.execute_batch(
            "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5);
             INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list,
                 shared_folders, rebuildable, created_ms) VALUES ('p', 'app', 'o', 'git', '/x', 'main', '[]', '[]', '[]', 6);
             INSERT INTO workspace (workspace_id, project_id, name, state, created_ms) VALUES ('w', 'p', 'caracas', 2, 7);",
        )
        .expect("rows of part 3");
        drop(conn);

        let store = Store::open(&path, 9_000).expect("open");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        assert_eq!(SCHEMA_VERSION, 23);
        // The old rows read with the defaults of the new columns.
        let organization = store.organization("o").expect("read").expect("the organization");
        assert_eq!(
            (organization.name.as_str(), organization.account_change.as_str()),
            ("Old", "automatic")
        );
        let workspace = store.workspace("w").expect("read").expect("the workspace");
        assert_eq!((workspace.name.as_str(), workspace.archived_ms), ("caracas", 0));
        let (checkpoint, choices, archived): (Option<i64>, Option<String>, Option<i64>) = store
            .conn()
            .query_row(
                "SELECT archive_checkpoint, archive_choices, archived_ms FROM workspace WHERE workspace_id = 'w'",
                [],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .expect("the three columns");
        assert_eq!((checkpoint, choices, archived), (None, None, None));

        // The new values are written and read back.
        let mut workspace = workspace;
        workspace.archived_ms = 8_000;
        store.update_workspace(&workspace).expect("update");
        assert_eq!(store.workspace("w").expect("read").expect("the workspace").archived_ms, 8_000);
        workspace.archived_ms = 0;
        store.update_workspace(&workspace).expect("update");
        let archived: Option<i64> = store
            .conn()
            .query_row("SELECT archived_ms FROM workspace", [], |row| row.get(0))
            .expect("the column");
        assert_eq!(archived, None, "0 is stored as NULL");
        let mut organization = organization;
        organization.account_change = "manual".into();
        store.update_organization(&organization).expect("update");
        assert_eq!(store.organization("o").expect("read").expect("it").account_change, "manual");
        organization.account_change = String::new();
        store.update_organization(&organization).expect("update");
        assert_eq!(
            store.organization("o").expect("read").expect("it").account_change,
            "",
            "an empty value is kept: it means automatic too"
        );
        drop(store);

        // A second open runs nothing again.
        let store = Store::open(&path, 9_001).expect("open again");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    }

    /// CONTRACTS-7.md 12.2: a store of the build before part 7 (the five
    /// files, with a chat that the code of that build added) moves to the
    /// version of `0007_part7.sql` and keeps its rows.
    #[test]
    fn s7d_a_store_of_version_5_moves_to_6_and_keeps_its_chat() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        let conn = Connection::open(&path).expect("raw");
        for sql in &MIGRATIONS[..5] {
            conn.execute_batch(sql).expect("a file of before");
        }
        conn.pragma_update(None, "user_version", 5).expect("set");
        conn.execute_batch(
            "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5);
             INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list,
                 shared_folders, rebuildable, created_ms) VALUES ('p', 'app', 'o', 'git', '/x', 'main', '[]', '[]', '[]', 6);
             INSERT INTO workspace (workspace_id, project_id, name, state, created_ms) VALUES ('w', 'p', 'caracas', 2, 7);",
        )
        .expect("rows of before");
        // The chat goes in through the code of the store of version 5.
        let old = Store { conn };
        let chat = ChatRow {
            chat_id: "c".into(),
            workspace_id: "w".into(),
            agent: "claude".into(),
            account: "a".into(),
            title: "Fix it".into(),
            model: String::new(),
            effort: String::new(),
            native_session_id: "session-1".into(),
            last_seq: 12,
            cuts: 0,
            created_ms: 8,
            active_ms: 9,
        };
        old.insert_chat(&chat).expect("a chat of before");
        drop(old);

        let store = Store::open(&path, 9_000).expect("open");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        assert_eq!(SCHEMA_VERSION, 23);
        assert_eq!(store.chat("c").expect("read").expect("the chat"), chat);
        assert_eq!(store.chats().expect("all").len(), 1);
        // The new table is there, empty, with the check of 12.2.
        let count: i64 = store
            .conn()
            .query_row("SELECT count(*) FROM push_target", [], |row| row.get(0))
            .expect("the table");
        assert_eq!(count, 0);
        // The columns of 12.2 exactly: name, type, NOT NULL, place in the key.
        let mut statement = store.conn().prepare("PRAGMA table_info(push_target)").expect("the columns");
        let columns: Vec<(String, String, bool, i64)> = statement
            .query_map([], |row| Ok((row.get(1)?, row.get(2)?, row.get(3)?, row.get(5)?)))
            .expect("read")
            .collect::<std::result::Result<_, _>>()
            .expect("the columns");
        drop(statement);
        let column = |name: &str, kind: &str, not_null: bool, key: i64| (name.to_string(), kind.to_string(), not_null, key);
        assert_eq!(
            columns,
            vec![
                column("device_id", "TEXT", false, 1),
                column("token", "TEXT", true, 0),
                column("environment", "TEXT", true, 0),
                column("topic", "TEXT", true, 0),
                column("updated_ms", "INTEGER", true, 0),
            ]
        );
        let insert =
            "INSERT INTO push_target (device_id, token, environment, topic, updated_ms) VALUES (?1, 'ab', ?2, 'com.marclamy.bastion', 1)";
        store.conn().execute(insert, ["d1", "sandbox"]).expect("sandbox");
        store.conn().execute(insert, ["d2", "production"]).expect("production");
        assert!(store.conn().execute(insert, ["d3", "SANDBOX"]).is_err(), "only the two words");
        assert!(
            store.conn().execute(insert, ["d1", "production"]).is_err(),
            "one row for each device"
        );
        drop(store);

        // A second open runs nothing again.
        let store = Store::open(&path, 9_001).expect("open again");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        assert_eq!(store.chat("c").expect("read").expect("the chat"), chat);
    }

    /// CONTRACTS-8.md 10.1: a store of part 7 (the six files) moves to the
    /// version of `0006_part8.sql`. Its workspace reads with the defaults of
    /// the four columns, which then read back what is written.
    #[test]
    fn s8_a_store_of_version_6_moves_to_7_with_the_columns_of_a_move() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        let conn = Connection::open(&path).expect("raw");
        for sql in &MIGRATIONS[..6] {
            conn.execute_batch(sql).expect("a file of before");
        }
        conn.pragma_update(None, "user_version", 6).expect("set");
        conn.execute_batch(
            "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5);
             INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list,
                 shared_folders, rebuildable, created_ms) VALUES ('p', 'app', 'o', 'git', '/x', 'main', '[]', '[]', '[]', 6);
             INSERT INTO workspace (workspace_id, project_id, name, state, created_ms) VALUES ('w', 'p', 'caracas', 2, 7);",
        )
        .expect("rows of before");
        drop(conn);

        let store = Store::open(&path, 9_000).expect("open");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        let mut workspace = store.workspace("w").expect("read").expect("the workspace");
        assert_eq!(
            (
                workspace.moved_to_host_id.as_str(),
                workspace.moved_ms,
                workspace.came_from_host_id.as_str(),
                workspace.move_id.as_str()
            ),
            ("", 0, "", "")
        );
        workspace.state = bastion_protocol::pb::WorkspaceState::Moved as i32;
        workspace.moved_to_host_id = "host-b".into();
        workspace.moved_ms = 8_000;
        workspace.came_from_host_id = "host-c".into();
        workspace.move_id = "move-1".into();
        store.update_workspace(&workspace).expect("update");
        assert_eq!(store.workspace("w").expect("read").expect("it"), workspace);
        let mut other = workspace.clone();
        other.workspace_id = "w2".into();
        other.name = "lima".into();
        store.insert_workspace(&other).expect("insert");
        assert_eq!(store.workspace("w2").expect("read").expect("it"), other);

        // The table `move`: one open move of a workspace on each side.
        let insert = "INSERT INTO move (move_id, workspace_id, side, state, created_ms) VALUES (?1, 'w', ?2, ?3, 1)";
        store.conn().execute(insert, ["m1", "out", "open"]).expect("an open move out");
        store.conn().execute(insert, ["m2", "in", "open"]).expect("an open move in");
        assert!(store.conn().execute(insert, ["m3", "out", "open"]).is_err(), "one open move out");
        store.conn().execute(insert, ["m4", "out", "cancelled"]).expect("a move that ended");
        assert!(store.conn().execute(insert, ["m5", "up", "open"]).is_err(), "out or in only");
        drop(store);

        // A second open runs nothing again.
        let store = Store::open(&path, 9_001).expect("open again");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        assert_eq!(store.workspace("w").expect("read").expect("it"), workspace);
    }

    /// CONTRACTS-30.md 2.4: a store of the build before part 30 (the 21
    /// files, with rows of part 18 and a prompt that waits) moves to the
    /// version of `0033_part30.sql` and keeps its rows, which read with the
    /// defaults of the four new columns.
    #[test]
    fn s3001_a_store_of_version_21_moves_to_22_and_keeps_its_rows() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        let conn = Connection::open(&path).expect("raw");
        for sql in &MIGRATIONS[..21] {
            conn.execute_batch(sql).expect("a file of before");
        }
        assert_eq!(MIGRATION_FILES[20], "0032_workspace_groups.sql");
        assert_eq!(MIGRATION_FILES[21], "0033_part30.sql");
        conn.pragma_update(None, "user_version", 21).expect("set");
        conn.execute_batch(
            "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5);
             INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list,
                 shared_folders, rebuildable, created_ms) VALUES ('p', 'app', 'o', 'git', '/x', 'main', '[]', '[]', '[]', 6);
             INSERT INTO workspace (workspace_id, project_id, name, state, created_ms) VALUES ('w', 'p', 'caracas', 2, 7);
             INSERT INTO ask (ask_id, door, source_id, source_title, project_id, agent, model, effort, note, device_id,
                 created_ms, state) VALUES ('a1', 'idea', 'i1', 'An idea', 'p', 'claude', '', '', '', 'mac', 9, 'started');",
        )
        .expect("rows of before");
        // The chat goes in through the code of the store: its table did not change.
        let old = Store { conn };
        let chat = ChatRow {
            chat_id: "c".into(),
            workspace_id: "w".into(),
            agent: "claude".into(),
            account: "a".into(),
            title: "Fix it".into(),
            model: String::new(),
            effort: String::new(),
            native_session_id: "session-1".into(),
            last_seq: 12,
            cuts: 0,
            created_ms: 8,
            active_ms: 9,
        };
        old.insert_chat(&chat).expect("a chat of before");
        old.conn()
            .execute_batch(
                "INSERT INTO chat_prompt (chat_id, prompt_id, state, segment, \"offset\", accepted_ms)
                     VALUES ('c', 'p1', 'accepted', 1, 40, 7);
                 INSERT INTO chat_prompt (chat_id, prompt_id, state, segment, \"offset\", accepted_ms)
                     VALUES ('c', 'p2', 'delivered', 1, 10, 6);",
            )
            .expect("prompts of before");
        drop(old);

        let store = Store::open(&path, 9_000).expect("open");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        assert_eq!(SCHEMA_VERSION, 23);
        // Every row of before is there, with the default of each new column.
        let project = store.project("p").expect("read").expect("the project");
        assert_eq!((project.name.as_str(), project.chief), ("app", false));
        assert_eq!(store.chief_project().expect("read"), None);
        let workspace = store.workspace("w").expect("read").expect("the workspace");
        assert_eq!(
            (workspace.name.as_str(), workspace.level(), workspace.chief_thread_id.as_str()),
            ("caracas", bastion_protocol::pb::WorkspaceLevel::YouSteer, "")
        );
        assert_eq!(store.chat("c").expect("read").expect("the chat"), chat);
        let waiting = store.chat_prompt("c", "p1").expect("read").expect("the prompt");
        assert_eq!(
            (waiting.state, waiting.offset, waiting.author.as_str()),
            (bastion_protocol::pb::PromptState::Accepted, 40, "")
        );
        assert_eq!(store.chat_prompt("c", "p2").expect("read").expect("the prompt").author, "");
        assert_eq!(store.accepted_chat_prompts("c").expect("the queue"), [waiting]);
        assert_eq!(store.ask("a1").expect("read").expect("the ask").source_title, "An idea");

        // The four tables are there, empty and STRICT, each with its index.
        for (table, index) in [
            ("chief_action", "chief_action_state"),
            ("chief_item", "chief_item_open"),
            ("chief_decision", "chief_decision_workspace"),
            ("plan", "plan_state"),
        ] {
            let (strict, rows): (i64, i64) = store
                .conn()
                .query_row(
                    &format!("SELECT (SELECT strict FROM pragma_table_list WHERE name = '{table}'), (SELECT count(*) FROM {table})"),
                    [],
                    |row| Ok((row.get(0)?, row.get(1)?)),
                )
                .unwrap_or_else(|error| panic!("the table {table}: {error}"));
            assert_eq!((strict, rows), (1, 0), "{table}");
            let on: String = store
                .conn()
                .query_row(
                    "SELECT tbl_name FROM sqlite_schema WHERE type = 'index' AND name = ?1",
                    [index],
                    |row| row.get(0),
                )
                .unwrap_or_else(|error| panic!("the index {index}: {error}"));
            assert_eq!(on, table);
        }
        // A backup of version 21 was written before the migration ran.
        assert!(dir.path().join("bastion.db.v21.bak").exists());
        drop(store);

        // A second open runs nothing again.
        let store = Store::open(&path, 9_001).expect("open again");
        assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
        assert_eq!(store.chat("c").expect("read").expect("the chat"), chat);
    }

    #[test]
    fn p20_a_read_only_open_changes_nothing_and_cannot_write() {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = dir.path().join("bastion.db");
        assert!(
            Store::open_read_only(&path).is_err(),
            "a missing file is an error, and none is made"
        );
        assert!(!path.exists());
        drop(Store::open(&path, 1).expect("open"));
        let reader = Store::open_read_only(&path).expect("read only");
        assert_eq!(reader.first_organization_id().expect("read"), FIRST_ORGANIZATION_ID);
        assert!(reader.conn().execute("DELETE FROM organization", []).is_err());
    }

    #[test]
    fn p20_foreign_keys_are_on() {
        let store = Store::open_in_memory(1).expect("open");
        let refused = store.conn().execute(
            "INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list, shared_folders, rebuildable, created_ms)
             VALUES ('p', 'n', 'no-such-organization', 'git', '/x', 'main', '[]', '[]', '[]', 1)",
            [],
        );
        assert!(refused.is_err());
    }
}
