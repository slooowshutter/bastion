//! The backup that `Store::open` writes before it migrates an old database.

use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use pitwall_store::{Store, StoreError};
use rusqlite::Connection;

const FILES: [&str; 4] = [
    include_str!("../../migrations/0001_part2.sql"),
    include_str!("../../migrations/0002_part3.sql"),
    include_str!("../../migrations/0003_part6.sql"),
    include_str!("../../migrations/0004_part5.sql"),
];

/// A database as an older build left it: the first `version` files.
fn old_database(path: &Path, version: usize) {
    let conn = Connection::open(path).expect("raw");
    for sql in &FILES[..version] {
        conn.execute_batch(sql).expect("a migration file");
    }
    conn.pragma_update(None, "user_version", version as u32).expect("set");
    conn.execute(
        "INSERT INTO organization (organization_id, name, created_ms) VALUES ('o', 'Old', 5)",
        [],
    )
    .expect("a row");
}

fn version_of(path: &Path) -> u32 {
    let conn = Connection::open(path).expect("raw");
    conn.query_row("PRAGMA user_version", [], |row| row.get(0)).expect("version")
}

fn names(dir: &Path) -> Vec<String> {
    let mut all: Vec<String> = std::fs::read_dir(dir)
        .expect("list")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    all.sort();
    all
}

fn baks(dir: &Path) -> Vec<String> {
    names(dir).into_iter().filter(|name| name.ends_with(".bak")).collect()
}

#[test]
fn an_old_database_leaves_a_backup_of_its_old_version() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    old_database(&path, 2);

    let store = Store::open(&path, 9_000).expect("open");
    assert_eq!(store.version().expect("version"), pitwall_store::SCHEMA_VERSION);
    drop(store);

    let backup = dir.path().join("pitwall.db.v2.bak");
    assert_eq!(std::fs::metadata(&backup).expect("backup").permissions().mode() & 0o777, 0o600);
    assert_eq!(version_of(&backup), 2);
    let conn = Connection::open(&backup).expect("raw");
    let name: String = conn
        .query_row("SELECT name FROM organization", [], |row| row.get(0))
        .expect("the row");
    assert_eq!(name, "Old");
}

#[test]
fn the_backup_has_rows_that_only_the_wal_file_held() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("it's.db");
    old_database(&path, 2);
    let conn = Connection::open(&path).expect("raw");
    conn.query_row("PRAGMA journal_mode = WAL", [], |_| Ok(())).expect("wal");
    conn.execute("UPDATE organization SET name = 'Late'", []).expect("update");
    // The connection stays open: the change is in the -wal file.
    let store = Store::open(&path, 9_000).expect("open");
    drop(store);
    drop(conn);

    let conn = Connection::open(dir.path().join("it's.db.v2.bak")).expect("raw");
    let name: String = conn
        .query_row("SELECT name FROM organization", [], |row| row.get(0))
        .expect("the row");
    assert_eq!(name, "Late");
}

#[test]
fn a_new_database_and_an_up_to_date_one_leave_no_backup() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    drop(Store::open(&path, 1).expect("new"));
    assert!(baks(dir.path()).is_empty());
    drop(Store::open(&path, 2).expect("up to date"));
    assert!(baks(dir.path()).is_empty());
}

#[test]
fn read_only_and_in_memory_opens_make_no_backup() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    old_database(&path, 2);
    drop(Store::open_read_only(&path).expect("read only"));
    drop(Store::open_in_memory(1).expect("memory"));
    assert!(baks(dir.path()).is_empty());
    assert_eq!(version_of(&path), 2);
}

#[test]
fn only_the_three_backups_of_highest_version_stay() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    for version in 1..=4 {
        std::fs::write(dir.path().join(format!("pitwall.db.v{version}.bak")), b"old").expect("by hand");
    }
    std::fs::write(dir.path().join("pitwall.db.v9.bak.keep"), b"keep").expect("by hand");
    std::fs::write(dir.path().join("other.db.v1.bak"), b"other").expect("by hand");
    old_database(&path, 4);

    drop(Store::open(&path, 9_000).expect("open"));

    assert_eq!(
        names(dir.path()),
        [
            "other.db.v1.bak",
            "pitwall.db",
            "pitwall.db.v2.bak",
            "pitwall.db.v3.bak",
            "pitwall.db.v4.bak",
            "pitwall.db.v9.bak.keep",
        ]
        .map(String::from)
    );
    // The v4 file of the hand was replaced by a real backup.
    assert_eq!(version_of(&dir.path().join("pitwall.db.v4.bak")), 4);
    assert_eq!(std::fs::read(dir.path().join("other.db.v1.bak")).expect("read"), b"other");
}

#[test]
fn a_backup_that_cannot_be_written_stops_the_open_and_keeps_the_version() {
    let dir = tempfile::tempdir().expect("temp dir");
    let path = dir.path().join("pitwall.db");
    old_database(&path, 2);
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o500)).expect("read only folder");

    let result = Store::open(&path, 9_000);

    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).expect("restore");
    match result {
        Err(StoreError::Backup(text)) => assert!(text.ends_with("pitwall.db.v2.bak"), "{text}"),
        Err(other) => panic!("another error: {other}"),
        Ok(_) => panic!("the open must fail"),
    }
    assert_eq!(version_of(&path), 2);
    assert!(baks(dir.path()).is_empty());
}
