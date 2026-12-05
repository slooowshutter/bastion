//! Card E1902 (CONTRACTS-2.md 2.1): the record of each migration in the
//! table `schema_migrations`, an older build on a database of a newer build,
//! and the check after a migration. The "older build" is this build, on a
//! database whose `user_version` and rows are written above `SCHEMA_VERSION`
//! by hand, as a newer build would leave them.

use std::path::Path;

use bastion_store::{SCHEMA_VERSION, Store, StoreError};
use rusqlite::Connection;

/// The files of `MIGRATIONS`, in its order (the order of the merges).
const FILES: [(&str, &str); 22] = [
    ("0001_part2.sql", include_str!("../../migrations/0001_part2.sql")),
    ("0002_part3.sql", include_str!("../../migrations/0002_part3.sql")),
    ("0003_part6.sql", include_str!("../../migrations/0003_part6.sql")),
    ("0004_part5.sql", include_str!("../../migrations/0004_part5.sql")),
    ("0005_part4.sql", include_str!("../../migrations/0005_part4.sql")),
    ("0007_part7.sql", include_str!("../../migrations/0007_part7.sql")),
    ("0006_part8.sql", include_str!("../../migrations/0006_part8.sql")),
    ("0008_part10.sql", include_str!("../../migrations/0008_part10.sql")),
    ("0009_part11.sql", include_str!("../../migrations/0009_part11.sql")),
    ("0014_part15.sql", include_str!("../../migrations/0014_part15.sql")),
    ("0010_part12.sql", include_str!("../../migrations/0010_part12.sql")),
    ("0011_part12_servers.sql", include_str!("../../migrations/0011_part12_servers.sql")),
    ("0012_part12_modes.sql", include_str!("../../migrations/0012_part12_modes.sql")),
    ("0013_part12_logs.sql", include_str!("../../migrations/0013_part12_logs.sql")),
    ("0025_part18.sql", include_str!("../../migrations/0025_part18.sql")),
    ("0021_part17.sql", include_str!("../../migrations/0021_part17.sql")),
    (
        "0016_continue_at_reset.sql",
        include_str!("../../migrations/0016_continue_at_reset.sql"),
    ),
    (
        "0029_workspace_title.sql",
        include_str!("../../migrations/0029_workspace_title.sql"),
    ),
    ("0030_x_marks.sql", include_str!("../../migrations/0030_x_marks.sql")),
    ("0031_phone_bridge.sql", include_str!("../../migrations/0031_phone_bridge.sql")),
    (
        "0032_workspace_groups.sql",
        include_str!("../../migrations/0032_workspace_groups.sql"),
    ),
    ("0033_part30.sql", include_str!("../../migrations/0033_part30.sql")),
    ("0035_project_icons.sql", include_str!("../../migrations/0035_project_icons.sql")),
];

/// `shasum -a 256 engine/migrations/0001_part2.sql`: the file is frozen.
const SHA_0001: &str = "e707ac29b0b23d16cd55e8210c5f2ebd2a9b637f68fd009e77d0dd3a2b6d1124";

/// One row of `schema_migrations`.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Row {
    version: u32,
    file: String,
    sha256: String,
    additive: i64,
    build: String,
    ran_ms: i64,
}

fn rows(path: &Path) -> Vec<Row> {
    let conn = Connection::open(path).expect("raw");
    let mut statement = conn
        .prepare("SELECT version, file, sha256, additive, build, ran_ms FROM schema_migrations ORDER BY version")
        .expect("the table");
    statement
        .query_map([], |row| {
            Ok(Row {
                version: row.get(0)?,
                file: row.get(1)?,
                sha256: row.get(2)?,
                additive: row.get(3)?,
                build: row.get(4)?,
                ran_ms: row.get(5)?,
            })
        })
        .expect("read")
        .collect::<Result<_, _>>()
        .expect("the rows")
}

fn version_of(path: &Path) -> u32 {
    let conn = Connection::open(path).expect("raw");
    conn.query_row("PRAGMA user_version", [], |row| row.get(0)).expect("version")
}

fn has_table(path: &Path, name: &str) -> bool {
    let conn = Connection::open(path).expect("raw");
    conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = ?1)",
        [name],
        |row| row.get(0),
    )
    .expect("sqlite_schema")
}

/// A database as a build before this card left it: the first `version`
/// files, run by hand, and no `schema_migrations`.
fn old_database(path: &Path, version: usize) {
    let conn = Connection::open(path).expect("raw");
    for (_, sql) in &FILES[..version] {
        conn.execute_batch(sql).expect("a migration file");
    }
    conn.pragma_update(None, "user_version", version as u32).expect("set");
    conn.execute(
        "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5)",
        [],
    )
    .expect("a row");
}

/// What a newer build leaves after it ran `later` migrations that this build
/// does not have: each is a new table, and the row of each says `additive`.
fn newer(path: &Path, later: &[(&str, bool)]) {
    drop(Store::open(path, 1_000).expect("open"));
    let conn = Connection::open(path).expect("raw");
    for (offset, (file, additive)) in later.iter().enumerate() {
        let version = SCHEMA_VERSION + 1 + offset as u32;
        conn.execute_batch(&format!("CREATE TABLE later_{version} (x TEXT NOT NULL) STRICT;"))
            .expect("a newer table");
        conn.execute(
            "INSERT INTO schema_migrations (version, file, sha256, additive, build, ran_ms) VALUES (?1, ?2, 'ab', ?3, 'newer', 7)",
            rusqlite::params![version, file, i64::from(*additive)],
        )
        .expect("a newer row");
    }
    conn.pragma_update(None, "user_version", SCHEMA_VERSION + later.len() as u32)
        .expect("set");
}

fn refused(result: bastion_store::Result<Store>) -> (u32, u32, String) {
    match result {
        Err(error @ StoreError::Newer { found, known, .. }) => (found, known, error.to_string()),
        Err(other) => panic!("another error: {other}"),
        Ok(_) => panic!("the open must be refused"),
    }
}

#[test]
fn e1902_each_migration_that_runs_writes_its_row() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    drop(Store::open(&path, 4_000).expect("open"));

    let rows = rows(&path);
    assert_eq!(rows.len(), SCHEMA_VERSION as usize);
    for (row, (version, (file, _))) in rows.iter().zip((1..).zip(FILES)) {
        assert_eq!(row.version, version);
        assert_eq!(row.file, file);
        assert_eq!(row.additive, 1, "{file} only adds");
        assert_eq!(row.build, bastion_core::BUILD);
        assert_eq!(row.ran_ms, 4_000);
        assert_eq!(row.sha256.len(), 64);
    }
    assert_eq!(rows[0].sha256, SHA_0001);

    // A second open writes nothing again.
    drop(Store::open(&path, 5_000).expect("open again"));
    assert_eq!(self::rows(&path), rows);
}

#[test]
fn e1902_the_versions_that_ran_before_the_record_are_filled_in() {
    // An up-to-date database of a build before this card.
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    old_database(&path, FILES.len());
    assert!(!has_table(&path, "schema_migrations"));
    drop(Store::open(&path, 4_000).expect("open"));
    let all = rows(&path);
    assert_eq!(all.len(), FILES.len());
    for (row, (version, (file, _))) in all.iter().zip((1..).zip(FILES)) {
        assert_eq!(
            (row.version, row.file.as_str(), row.additive, row.build.as_str(), row.ran_ms),
            (version, file, 1, "unknown", 0)
        );
    }
    assert_eq!(all[0].sha256, SHA_0001);

    // A database of version 9: rows 1 to 9 are filled in, the others ran now.
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    old_database(&path, 9);
    drop(Store::open(&path, 6_000).expect("open"));
    let all = rows(&path);
    assert_eq!(all.len(), SCHEMA_VERSION as usize);
    for row in &all {
        let (build, ran_ms) = if row.version <= 9 {
            ("unknown", 0)
        } else {
            (bastion_core::BUILD, 6_000)
        };
        assert_eq!((row.build.as_str(), row.ran_ms), (build, ran_ms), "{row:?}");
    }
}

#[test]
fn e1902_a_migration_that_fails_leaves_no_row() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let last = FILES.len();
    old_database(&path, last - 1);
    // The last file (the icons of projects, CONTRACTS-32.md section 11)
    // makes the table `project_icon`: here it is there already, so the file
    // fails in its transaction.
    Connection::open(&path)
        .expect("raw")
        .execute_batch("CREATE TABLE project_icon (project_id TEXT);")
        .expect("the table in the way");

    match Store::open(&path, 9_000) {
        Err(StoreError::Sql(_)) => {}
        Err(other) => panic!("another error: {other}"),
        Ok(_) => panic!("the last migration must fail"),
    }
    assert_eq!(version_of(&path), last as u32 - 1);
    let versions: Vec<u32> = rows(&path).iter().map(|row| row.version).collect();
    assert_eq!(versions, (1..last as u32).collect::<Vec<_>>(), "no row for the file that failed");
}

#[test]
fn e1902_an_older_build_uses_a_newer_store_that_only_adds() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    newer(&path, &[("0015_later.sql", true), ("0016_more.sql", true)]);
    // A newer column of an old table, with its default.
    let conn = Connection::open(&path).expect("raw");
    let later = SCHEMA_VERSION + 1;
    conn.execute_batch(&format!(
        "ALTER TABLE engine ADD COLUMN note TEXT NOT NULL DEFAULT 'newer';
         INSERT INTO later_{later} (x) VALUES ('kept');"
    ))
    .expect("newer changes");
    drop(conn);
    let before = rows(&path);
    let found = SCHEMA_VERSION + 2;

    let store = Store::open(&path, 9_000).expect("an older build opens it");
    assert_eq!(store.version().expect("version"), found);
    store.check_newer().expect("doctor sees it as usable");
    store.set_engine_value("host_id", "h-1").expect("a write");
    assert_eq!(store.engine_value("host_id").expect("read").as_deref(), Some("h-1"));
    drop(store);

    // Nothing of the newer build changed, and its new column has its default.
    assert_eq!(version_of(&path), found);
    assert_eq!(rows(&path), before);
    let conn = Connection::open(&path).expect("raw");
    let kept: String = conn
        .query_row(&format!("SELECT x FROM later_{later}"), [], |row| row.get(0))
        .expect("the newer row");
    assert_eq!(kept, "kept");
    let note: String = conn
        .query_row("SELECT note FROM engine WHERE key = 'host_id'", [], |row| row.get(0))
        .expect("the newer column");
    assert_eq!(note, "newer");
    drop(conn);

    // A second open, and the read-only open of doctor, are the same.
    drop(Store::open(&path, 9_001).expect("open again"));
    Store::open_read_only(&path).expect("read only").check_newer().expect("usable");
}

#[test]
fn e1902_a_newer_store_that_does_not_only_add_is_refused() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    newer(&path, &[("0015_later.sql", true), ("0016_drop.sql", false)]);
    for version in [12, 13] {
        std::fs::write(dir.path().join(format!("bastion.db.v{version}.bak")), b"old").expect("a backup");
    }
    let before = rows(&path);
    let found = SCHEMA_VERSION + 2;

    let (got, known, text) = refused(Store::open(&path, 9_000));
    assert_eq!((got, known), (found, SCHEMA_VERSION));
    for part in [
        format!("the store has version {found}"),
        format!("this build knows version {SCHEMA_VERSION}"),
        format!("version {found} (0016_drop.sql) does not only add"),
        "The backups beside it: bastion.db.v12.bak, bastion.db.v13.bak.".to_string(),
    ] {
        assert!(text.contains(&part), "{part:?} is not in {text:?}");
    }
    assert_eq!(version_of(&path), found);
    assert_eq!(rows(&path), before);

    let reader = Store::open_read_only(&path).expect("read only");
    assert!(matches!(reader.check_newer(), Err(StoreError::Newer { .. })));
}

#[test]
fn e1902_a_newer_version_with_no_row_is_refused() {
    // The next version, and no row for it.
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    newer(&path, &[]);
    Connection::open(&path)
        .expect("raw")
        .pragma_update(None, "user_version", SCHEMA_VERSION + 1)
        .expect("set");
    let (_, _, text) = refused(Store::open(&path, 9_000));
    let next = SCHEMA_VERSION + 1;
    assert!(text.contains(&format!("version {next} has no record of what it changed")), "{text}");
    assert!(text.contains("There is no backup beside it."), "{text}");
    assert_eq!(version_of(&path), next);

    // A gap: rows for the next version and the third, none for the second.
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    newer(&path, &[("0015_a.sql", true), ("0016_b.sql", true), ("0017_c.sql", true)]);
    Connection::open(&path)
        .expect("raw")
        .execute("DELETE FROM schema_migrations WHERE version = ?1", [SCHEMA_VERSION + 2])
        .expect("delete");
    let (_, _, text) = refused(Store::open(&path, 9_000));
    let gap = SCHEMA_VERSION + 2;
    assert!(text.contains(&format!("version {gap} has no record")), "{text}");
}

#[test]
fn e1902_a_newer_store_with_no_record_at_all_is_refused_and_not_changed() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    let conn = Connection::open(&path).expect("raw");
    conn.execute_batch("CREATE TABLE t (x TEXT);").expect("a table");
    conn.pragma_update(None, "user_version", SCHEMA_VERSION + 6).expect("set");
    drop(conn);

    let (found, _, text) = refused(Store::open(&path, 9_000));
    assert_eq!(found, SCHEMA_VERSION + 6);
    assert!(text.contains("it holds no record of its migrations"), "{text}");
    assert!(!has_table(&path, "schema_migrations"), "the refusal made the table");
    assert_eq!(version_of(&path), SCHEMA_VERSION + 6);
}

#[test]
fn e1902_a_failed_check_after_the_migration_puts_the_backup_back() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    old_database(&path, 2);
    // A project of an organization that is not there: foreign_key_check
    // fails after the migration.
    let conn = Connection::open(&path).expect("raw");
    conn.execute_batch(
        "PRAGMA foreign_keys = OFF;
         INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list,
             shared_folders, rebuildable, created_ms) VALUES ('p', 'app', 'gone', 'git', '/x', 'main', '[]', '[]', '[]', 6);",
    )
    .expect("a broken row");
    drop(conn);

    let text = match Store::open(&path, 9_000) {
        Err(error @ StoreError::Check(_)) => error.to_string(),
        Err(other) => panic!("another error: {other}"),
        Ok(_) => panic!("the check must fail"),
    };
    for part in [
        "foreign_key_check: a row of project points to a missing row of organization",
        "The backup bastion.db.v2.bak was put back: the store has version 2 again.",
    ] {
        assert!(text.contains(part), "{part:?} is not in {text:?}");
    }
    // The file is the backup: version 2, its rows, no record table, and no
    // file of the failed migration beside it.
    assert!(!dir.path().join("bastion.db-wal").exists());
    assert!(!dir.path().join("bastion.db.restore").exists());
    assert!(dir.path().join("bastion.db.v2.bak").exists(), "the backup stays");
    assert_eq!(version_of(&path), 2);
    assert!(!has_table(&path, "schema_migrations"));
    assert!(!has_table(&path, "push_target"), "a table of a later file");
    let conn = Connection::open(&path).expect("raw");
    let project: String = conn
        .query_row("SELECT organization_id FROM project", [], |row| row.get(0))
        .expect("the row");
    assert_eq!(project, "gone");
    use std::os::unix::fs::PermissionsExt;
    assert_eq!(std::fs::metadata(&path).expect("file").permissions().mode() & 0o777, 0o600);

    // With the row fixed, the next open migrates.
    conn.execute("DELETE FROM project", []).expect("fix");
    drop(conn);
    let store = Store::open(&path, 9_001).expect("open");
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
}

/// Review fix: `bastion chat rebuild-usage` may run beside an engine, so it
/// opens the store only at the version of its own build. Older or newer
/// (even a newer one that only adds), it is refused and left as it was: no
/// migration, no record table, no backup. A missing file is not made.
#[test]
fn e1902_a_tool_beside_the_engine_opens_only_a_store_of_its_own_version() {
    let dir = tempfile::tempdir().expect("temp dir");
    let refused = |result: bastion_store::Result<Store>| match result {
        Err(error @ StoreError::Refused(_)) => error.to_string(),
        Err(other) => panic!("another error: {other}"),
        Ok(_) => panic!("the open must be refused"),
    };

    let missing = dir.path().join("missing.db");
    assert!(Store::open_same_version(&missing).is_err());
    assert!(!missing.exists(), "the open made the file");

    let older = dir.path().join("older.db");
    old_database(&older, 2);
    let text = refused(Store::open_same_version(&older));
    assert!(
        text.contains(&format!("the store has version 2, and this build knows version {SCHEMA_VERSION}")),
        "{text}"
    );
    assert_eq!(version_of(&older), 2);
    assert!(!has_table(&older, "schema_migrations"), "the refusal made the table");
    assert!(!dir.path().join("older.db.v2.bak").exists(), "the refusal wrote a backup");

    let newer_path = dir.path().join("newer.db");
    newer(&newer_path, &[("0099_later.sql", true)]);
    let before = rows(&newer_path);
    let text = refused(Store::open_same_version(&newer_path));
    assert!(text.contains(&format!("the store has version {}", SCHEMA_VERSION + 1)), "{text}");
    assert_eq!(version_of(&newer_path), SCHEMA_VERSION + 1);
    assert_eq!(rows(&newer_path), before);

    let same = dir.path().join("same.db");
    drop(Store::open(&same, 1_000).expect("open"));
    let store = Store::open_same_version(&same).expect("a store of this version");
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    assert_eq!(rows(&same).len(), SCHEMA_VERSION as usize);
}

/// Card E1804 (CONTRACTS-18.md 11.1): a store of part 18 keeps every post,
/// each not read and in no category.
#[test]
fn e1804_the_migration_keeps_every_post_unread_and_in_no_category() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    old_database(&path, FILES.len() - 1);
    Connection::open(&path)
        .expect("raw")
        .execute_batch(
            "INSERT INTO x_post (post_id, seq, json, author_username, author_name, text, saved_ms)
             VALUES ('7', 1, '{}', 'ann', 'Ann', '', 5), ('8', 2, '{}', 'bob', 'Bob', '', 6);",
        )
        .expect("two posts");

    let store = Store::open(&path, 9_000).expect("open");
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    for post_id in ["7", "8"] {
        let post = store.x_post(post_id).expect("read").expect("kept");
        assert_eq!((post.read_ms, post.category.as_str()), (0, ""), "{post_id}");
    }
    assert_eq!(store.x_unread_count().expect("unread"), 2);
}

/// To-do 116 (CONTRACTS-2.md 6.8): a store from before the groups keeps
/// every workspace, each in no group, and has no group yet.
#[test]
fn e116_the_migration_keeps_every_workspace_in_no_group() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("bastion.db");
    old_database(&path, FILES.len() - 1);
    Connection::open(&path)
        .expect("raw")
        .execute_batch(
            "INSERT INTO project (project_id, name, organization_id, kind, main_path, base_branch, copy_list,
                 shared_folders, rebuildable, created_ms)
             VALUES ('p', 'alpha', 'o', 'git', '/x/alpha', 'main', '[]', '[]', '[]', 1);
             INSERT INTO workspace (workspace_id, project_id, name, state, created_ms)
             VALUES ('w1', 'p', 'oslo', 2, 5), ('w2', 'p', 'lima', 2, 6);",
        )
        .expect("two workspaces");

    let store = Store::open(&path, 9_000).expect("open");
    assert_eq!(store.version().expect("version"), SCHEMA_VERSION);
    let kept: Vec<(String, String)> = store
        .workspaces()
        .expect("read")
        .into_iter()
        .map(|workspace| (workspace.name, workspace.group_id))
        .collect();
    assert_eq!(kept, [("oslo".to_string(), String::new()), ("lima".to_string(), String::new())]);
    assert!(store.workspace_groups().expect("read").is_empty());
}
