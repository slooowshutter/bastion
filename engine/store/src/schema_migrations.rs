//! The record of the migrations in the database itself: the table
//! `schema_migrations` (CONTRACTS-2.md 2.1, card E1902). An older build reads
//! it to know whether it may use a database that a newer build migrated. The
//! table is made by `Store::open`, not by a file of `MIGRATIONS`, so that a
//! database of any version gets it.

use rusqlite::Connection;
use sha2::{Digest, Sha256};

use crate::{MIGRATION_FILES, MIGRATIONS, Result, StoreError, backup};

/// The build of a row for a version that ran before this table existed.
pub(crate) const UNKNOWN_BUILD: &str = "unknown";

const CREATE: &str = "CREATE TABLE IF NOT EXISTS schema_migrations (
  version   INTEGER PRIMARY KEY NOT NULL,
  file      TEXT NOT NULL,
  sha256    TEXT NOT NULL,
  additive  INTEGER NOT NULL CHECK (additive IN (0, 1)),
  build     TEXT NOT NULL,
  ran_ms    INTEGER NOT NULL
) STRICT";

/// A version that ran before this table existed keeps a row that is there.
const BACKFILL: &str = "INSERT OR IGNORE INTO schema_migrations (version, file, sha256, additive, build, ran_ms)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6)";

/// The migration that runs now is the truth, over any older row.
const RECORD: &str = "INSERT OR REPLACE INTO schema_migrations (version, file, sha256, additive, build, ran_ms)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6)";

/// Makes the table when it is missing, and a row for each version up to
/// `found` that has none, with the build `unknown` and the time 0: in one
/// transaction. `found` is at most the version of this build.
pub(crate) fn prepare(conn: &mut Connection, found: u32) -> Result<()> {
    let tx = conn.transaction()?;
    tx.execute_batch(CREATE)?;
    for (index, (sql, file)) in MIGRATIONS.iter().zip(MIGRATION_FILES).enumerate().take(found as usize) {
        insert(&tx, BACKFILL, index as u32 + 1, file, sql, UNKNOWN_BUILD, 0)?;
    }
    tx.commit()?;
    Ok(())
}

/// The row of the migration at `version`, written by the caller in the
/// transaction of that migration and its `user_version`.
pub(crate) fn record(conn: &Connection, version: u32, file: &str, sql: &str, build: &str, now_ms: u64) -> Result<()> {
    insert(conn, RECORD, version, file, sql, build, now_ms)
}

fn insert(conn: &Connection, statement: &str, version: u32, file: &str, sql: &str, build: &str, ran_ms: u64) -> Result<()> {
    conn.execute(
        statement,
        rusqlite::params![version, file, sha256(sql), i64::from(only_adds(sql)), build, ran_ms as i64],
    )?;
    Ok(())
}

/// For a database of version `found`, above `known`, the version of this
/// build: `Ok` when every version above `known` has its row and that row
/// says that it only adds. Else `StoreError::Newer`, with the first version
/// that fails and the backups beside the file. Reads only: a missing table
/// is a reason, never made here.
pub(crate) fn check_newer(conn: &Connection, found: u32, known: u32) -> Result<()> {
    let refused = |why: String| StoreError::Newer {
        found,
        known,
        why,
        backups: backup::shown(conn.path()),
    };
    let table: bool = conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'schema_migrations')",
        [],
        |row| row.get(0),
    )?;
    if !table {
        return Err(refused("it holds no record of its migrations".to_string()));
    }
    let mut statement =
        conn.prepare("SELECT version, file, additive FROM schema_migrations WHERE version > ?1 AND version <= ?2 ORDER BY version")?;
    let rows = statement.query_map([known, found], |row| {
        Ok((row.get::<_, i64>(0)?, row.get::<_, String>(1)?, row.get::<_, i64>(2)?))
    })?;
    let mut next = i64::from(known) + 1;
    for row in rows {
        let (version, file, additive) = row?;
        if version != next {
            break;
        }
        if additive != 1 {
            return Err(refused(format!("version {version} ({file}) does not only add")));
        }
        next += 1;
    }
    if next <= i64::from(found) {
        return Err(refused(format!("version {next} has no record of what it changed")));
    }
    Ok(())
}

/// `PRAGMA integrity_check` and `PRAGMA foreign_key_check`, after a
/// migration (CONTRACTS-2.md 2.1): what failed, or `None`.
pub(crate) fn check(conn: &Connection) -> Option<String> {
    match conn.query_row("PRAGMA integrity_check(1)", [], |row| row.get::<_, String>(0)) {
        Ok(answer) if answer == "ok" => {}
        Ok(answer) => return Some(format!("integrity_check: {answer}")),
        Err(error) => return Some(format!("integrity_check: {error}")),
    }
    use rusqlite::OptionalExtension;
    let broken = conn
        .query_row("PRAGMA foreign_key_check", [], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(2)?))
        })
        .optional();
    match broken {
        Ok(None) => None,
        Ok(Some((table, parent))) => Some(format!("foreign_key_check: a row of {table} points to a missing row of {parent}")),
        Err(error) => Some(format!("foreign_key_check: {error}")),
    }
}

/// The SHA-256 of the text of a file, in lower-case hex.
fn sha256(text: &str) -> String {
    Sha256::digest(text.as_bytes()).iter().map(|byte| format!("{byte:02x}")).collect()
}

/// Whether a migration only adds: no statement is `DROP TABLE`, `ALTER
/// TABLE <name> DROP` or `ALTER TABLE <name> RENAME`, outside comments,
/// strings and quoted names. The rule of `scripts/migrations-check.py`,
/// which the gate runs on every new file, so that the record says what the
/// gate checked.
pub(crate) fn only_adds(sql: &str) -> bool {
    clean(sql).split(';').all(|statement| !forbidden(&words(statement)))
}

/// The SQL without comments: a string becomes `''`, a quoted name (`"x"`,
/// `` `x` `` or `[x]`) `qq`, as `clean` of the Python check.
fn clean(sql: &str) -> String {
    let chars: Vec<char> = sql.chars().collect();
    let mut out = String::with_capacity(sql.len());
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        let next = chars.get(i + 1).copied();
        if c == '-' && next == Some('-') {
            while i < chars.len() && chars[i] != '\n' {
                i += 1;
            }
            out.push(' ');
        } else if c == '/' && next == Some('*') {
            i += 2;
            while i < chars.len() && !(chars[i] == '*' && chars.get(i + 1) == Some(&'/')) {
                i += 1;
            }
            i += 2;
            out.push(' ');
        } else if matches!(c, '\'' | '"' | '`') {
            i += 1;
            while i < chars.len() {
                if chars[i] == c {
                    // A doubled quote is a quote.
                    if chars.get(i + 1) == Some(&c) {
                        i += 2;
                        continue;
                    }
                    break;
                }
                i += 1;
            }
            i += 1;
            out.push_str(if c == '\'' { "''" } else { " qq " });
        } else if c == '[' {
            // A name in brackets, as SQLite takes from MS Access: no quote inside.
            while i < chars.len() && chars[i] != ']' {
                i += 1;
            }
            i += 1;
            out.push_str(" qq ");
        } else {
            out.push(c);
            i += 1;
        }
    }
    out
}

/// The words of a statement in upper case: a word is a run of letters,
/// digits, `_` and `$`; any other character but a space is a word alone.
fn words(statement: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    let mut word = String::new();
    for c in statement.chars() {
        if c.is_alphanumeric() || c == '_' || c == '$' {
            word.extend(c.to_uppercase());
            continue;
        }
        if !word.is_empty() {
            out.push(std::mem::take(&mut word));
        }
        if !c.is_whitespace() {
            out.push(c.to_string());
        }
    }
    if !word.is_empty() {
        out.push(word);
    }
    out
}

/// A name: a word that starts with a letter or `_`.
fn is_name(word: &str) -> bool {
    word.chars().next().is_some_and(|c| c.is_alphabetic() || c == '_')
}

fn forbidden(words: &[String]) -> bool {
    (0..words.len()).any(|at| {
        let is = |offset: usize, text: &str| words.get(at + offset).is_some_and(|word| word == text);
        if is(0, "DROP") && is(1, "TABLE") {
            return true;
        }
        if !(is(0, "ALTER") && is(1, "TABLE") && words.get(at + 2).is_some_and(|word| is_name(word))) {
            return false;
        }
        // `<schema>.<name>` or `<name>`, then DROP or RENAME.
        let after = if is(3, ".") && words.get(at + 4).is_some_and(|word| is_name(word)) {
            5
        } else {
            3
        };
        is(after, "DROP") || is(after, "RENAME")
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The texts of the selftest of `scripts/migrations-check.py`.
    const BAD: [&str; 26] = [
        "DROP TABLE chat;",
        "drop table chat;",
        "DROP\n  TABLE IF EXISTS chat;",
        "drop table \"chat\";",
        "DROP TABLE main.chat;",
        "ALTER TABLE chat DROP COLUMN title;",
        "alter table chat drop title;",
        "ALTER\nTABLE\tchat\nDROP\nCOLUMN title;",
        "ALTER TABLE \"chat\" DROP COLUMN title;",
        "ALTER TABLE `chat` DROP COLUMN title;",
        "ALTER TABLE main.chat DROP COLUMN title;",
        "ALTER TABLE main.\"chat\" DROP COLUMN title;",
        "ALTER TABLE [chat] DROP COLUMN title;",
        "ALTER TABLE main.[chat] DROP COLUMN title;",
        "ALTER TABLE [main].[chat] DROP COLUMN [title];",
        "ALTER TABLE chat RENAME TO conversation;",
        "alter table chat rename to conversation;",
        "ALTER TABLE chat\n  RENAME\n  TO conversation;",
        "ALTER TABLE \"chat\" RENAME TO \"conversation\";",
        "ALTER TABLE [chat] RENAME TO [conversation];",
        "ALTER TABLE `chat` RENAME COLUMN `title` TO `name`;",
        "ALTER TABLE chat RENAME COLUMN title TO name;",
        "alter table chat rename title to name;",
        "ALTER TABLE chat RENAME COLUMN \"title\" TO 'name';",
        "SELECT 1; /* ok */ DROP TABLE chat;",
        "CREATE TRIGGER t AFTER INSERT ON a BEGIN DROP TABLE b; END;",
    ];
    const GOOD: [&str; 20] = [
        "",
        "CREATE TABLE chat (id TEXT) STRICT;",
        "ALTER TABLE chat ADD COLUMN title TEXT NOT NULL DEFAULT '';",
        "alter table main.chat add column title text;",
        "CREATE INDEX i ON chat (id);",
        "DROP INDEX i;",
        "DROP TRIGGER t;",
        "DROP VIEW v;",
        "DROP INDEX IF EXISTS i; CREATE VIEW v AS SELECT 1;",
        "-- DROP TABLE chat;\nCREATE TABLE a (x TEXT);",
        "/* ALTER TABLE chat DROP COLUMN title; */ CREATE TABLE a (x TEXT);",
        "/* a\nDROP TABLE chat;\n*/ SELECT 1;",
        "INSERT INTO a VALUES ('DROP TABLE chat;');",
        "INSERT INTO a VALUES ('it''s; DROP TABLE chat; ok');",
        "CREATE TABLE a (\"DROP TABLE x\" TEXT);",
        "CREATE TABLE a (`ALTER TABLE x RENAME TO y` TEXT);",
        "CREATE TABLE a ([DROP TABLE x] TEXT, [ALTER TABLE y DROP z] TEXT);",
        "ALTER TABLE [a] ADD COLUMN [rename] TEXT;",
        "CREATE TABLE dropped_table (rename TEXT, drop_x TEXT);",
        "ALTER TABLE a ADD COLUMN rename_to TEXT; -- ALTER TABLE a RENAME TO b",
    ];

    #[test]
    fn e1902_the_rule_of_additive_is_the_rule_of_the_gate() {
        for sql in BAD {
            for text in [sql.to_string(), sql.to_uppercase(), sql.to_lowercase()] {
                assert!(!only_adds(&text), "not found: {text:?}");
            }
        }
        for sql in GOOD {
            assert!(only_adds(sql), "found in an allowed text: {sql:?}");
        }
    }

    #[test]
    fn e1902_every_migration_of_this_build_only_adds() {
        for (sql, file) in MIGRATIONS.iter().zip(MIGRATION_FILES) {
            assert!(only_adds(sql), "{file}");
        }
    }

    #[test]
    fn e1902_each_file_name_is_the_file_of_its_place() {
        let folder = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../migrations");
        for (index, (sql, file)) in MIGRATIONS.iter().zip(MIGRATION_FILES).enumerate() {
            let text = std::fs::read_to_string(folder.join(file)).unwrap_or_else(|error| panic!("{file}: {error}"));
            assert_eq!(&text, sql, "place {} is not {file}", index + 1);
        }
    }

    #[test]
    fn e1902_the_hash_is_sha_256_in_hex() {
        assert_eq!(sha256(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
        assert_eq!(sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    }
}
