//! Card E707b. The table `push_target`: the push token of each paired phone
//! (CONTRACTS-7.md 12.2, 7.3). Migration `0007_part7.sql` makes it.
//!
//! The column `environment` holds `sandbox` or `production`; the row holds
//! `pb::PushEnvironment::Sandbox` or `Production`. `UNSPECIFIED` is never
//! stored.

use bastion_protocol::pb;
use rusqlite::params;
use rusqlite::types::Value;

use crate::{Result, Store, StoreError};

/// How many characters of a token a log line shows (7.3).
const TOKEN_LOG_CHARS: usize = 8;

/// A token shorter than this is shown by its length alone: its first 8
/// characters would be most of it, or all of it (the notes of the second
/// round of E707b). Apple's tokens are 64 characters today.
const TOKEN_LOG_MIN_CHARS: usize = 32;

/// A device token as a log line or a `Debug` may show it (7.3): the first 8
/// characters of a token of 32 or more, and of a shorter one its length and
/// nothing else, so a token is never shown whole.
pub fn token_in_log(token: &str) -> String {
    let count = token.chars().count();
    if count < TOKEN_LOG_MIN_CHARS {
        return format!("({count} characters)");
    }
    let head: String = token.chars().take(TOKEN_LOG_CHARS).collect();
    format!("{head}…")
}

/// A row of `push_target` that does not read as a `PushTargetRow`: a value
/// that the schema should not hold. No `Debug` that shows its token.
pub struct BadPushRow {
    /// The device ID of the row, or a description when it is not text.
    pub device_id: String,
    /// `StoreError::Corrupt`, whose text names the device, never the token.
    pub error: StoreError,
    /// The five values of the row as they were read, so that its removal
    /// touches that row only, never a row that the device wrote since.
    values: [Value; 5],
}

impl std::fmt::Debug for BadPushRow {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BadPushRow")
            .field("device_id", &self.device_id)
            .field("error", &self.error)
            .finish_non_exhaustive()
    }
}

/// One row of `push_target`: what the device `device_id` gave in its last
/// `register_push` (7.3). No `Debug` that shows the token: see below.
#[derive(Clone, PartialEq, Eq)]
pub struct PushTargetRow {
    pub device_id: String,
    /// The device token of Apple, lower-case hex, as the device sent it.
    pub token: String,
    /// `SANDBOX` or `PRODUCTION`.
    pub environment: pb::PushEnvironment,
    /// The bundle ID of the app, for example "com.marclamy.bastion".
    pub topic: String,
    /// When the row was written, milliseconds since 1970.
    pub updated_ms: u64,
}

impl std::fmt::Debug for PushTargetRow {
    /// A log line names a token by its first 8 characters only (7.3).
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("PushTargetRow")
            .field("device_id", &self.device_id)
            .field("token", &format_args!("{}", token_in_log(&self.token)))
            .field("environment", &self.environment)
            .field("topic", &self.topic)
            .field("updated_ms", &self.updated_ms)
            .finish()
    }
}

impl Store {
    /// Writes the row of `row.device_id`, in place of the one before
    /// (7.3: "in place of the one before"). `StoreError::Invalid` for the
    /// environment `UNSPECIFIED`, and nothing is written. The other checks
    /// of 7.3 (the form of the token and of the topic) are the caller's.
    pub fn put_push_target(&self, row: &PushTargetRow) -> Result<()> {
        let environment = match row.environment {
            pb::PushEnvironment::Sandbox => "sandbox",
            pb::PushEnvironment::Production => "production",
            pb::PushEnvironment::Unspecified => {
                return Err(StoreError::Invalid("The push environment must be SANDBOX or PRODUCTION.".into()));
            }
        };
        let updated_ms = i64::try_from(row.updated_ms)
            .map_err(|_| StoreError::Invalid(format!("push_target.updated_ms does not fit: {}", row.updated_ms)))?;
        self.conn.execute(
            "INSERT OR REPLACE INTO push_target (device_id, token, environment, topic, updated_ms)
             VALUES (?1, ?2, ?3, ?4, ?5)",
            params![row.device_id, row.token, environment, row.topic, updated_ms],
        )?;
        Ok(())
    }

    /// Every row, in the order of `device_id`. A value of `environment` that
    /// is not `sandbox` or `production` is `StoreError::Corrupt`.
    pub fn push_targets(&self) -> Result<Vec<PushTargetRow>> {
        let (rows, bad) = self.read_push_targets()?;
        match bad.into_iter().next() {
            Some(bad) => Err(bad.error),
            None => Ok(rows),
        }
    }

    /// Every row that reads, in the order of `device_id`, and apart each row
    /// that does not (a value that the schema should not hold): one bad row
    /// must not stop the pushes of every phone (the notes of the second
    /// round of E707b). An error of SQLite itself is the error.
    pub fn read_push_targets(&self) -> Result<(Vec<PushTargetRow>, Vec<BadPushRow>)> {
        let mut statement = self
            .conn
            .prepare("SELECT device_id, token, environment, topic, updated_ms FROM push_target ORDER BY device_id")?;
        let raw = statement
            .query_map([], |row| {
                Ok([
                    row.get::<_, Value>(0)?,
                    row.get::<_, Value>(1)?,
                    row.get::<_, Value>(2)?,
                    row.get::<_, Value>(3)?,
                    row.get::<_, Value>(4)?,
                ])
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        let (mut rows, mut bad) = (Vec::new(), Vec::new());
        for values in raw {
            match read_row(&values) {
                Ok(row) => rows.push(row),
                Err((device_id, what)) => bad.push(BadPushRow {
                    error: StoreError::Corrupt(format!("push_target {device_id}: {what}")),
                    device_id,
                    values,
                }),
            }
        }
        Ok((rows, bad))
    }

    /// Removes the row `bad` only while it holds the very values that were
    /// read: a row that the device wrote since stays. Returns true when a
    /// row was removed.
    pub fn remove_bad_push_target(&self, bad: &BadPushRow) -> Result<bool> {
        let [device_id, token, environment, topic, updated_ms] = &bad.values;
        let removed = self.conn.execute(
            "DELETE FROM push_target WHERE device_id IS ?1 AND token IS ?2 AND environment IS ?3
             AND topic IS ?4 AND updated_ms IS ?5",
            params![device_id, token, environment, topic, updated_ms],
        )?;
        Ok(removed > 0)
    }

    /// Removes the row of the device. No row: `Ok`, nothing changes
    /// (`remove_push` is safe to repeat, 7.3).
    pub fn remove_push_target(&self, device_id: &str) -> Result<()> {
        self.conn
            .execute("DELETE FROM push_target WHERE device_id = ?1", params![device_id])?;
        Ok(())
    }

    /// Removes the row of the device only when it still holds `token`: the
    /// answer of Apple that a token is gone (7.3, "Answers") must not remove
    /// the newer token that the device registered while the push was on its
    /// way. Returns true when a row was removed.
    pub fn remove_push_token(&self, device_id: &str, token: &str) -> Result<bool> {
        let removed = self.conn.execute(
            "DELETE FROM push_target WHERE device_id = ?1 AND token = ?2",
            params![device_id, token],
        )?;
        Ok(removed > 0)
    }
}

/// One row of `push_target` as read, or the device and what is wrong with
/// it. The text names the device, never the token (7.3).
fn read_row(values: &[Value; 5]) -> std::result::Result<PushTargetRow, (String, String)> {
    let text = |value: &Value| match value {
        Value::Text(text) => Some(text.clone()),
        _ => None,
    };
    let [device_id, token, environment, topic, updated_ms] = values;
    let Some(device_id) = text(device_id) else {
        return Err(("(a device ID that is not text)".into(), "device_id is not text".into()));
    };
    let fail = |what: String| Err((device_id.clone(), what));
    let Some(token) = text(token) else {
        return fail("the token is not text".into());
    };
    let environment = match text(environment).as_deref() {
        Some("sandbox") => pb::PushEnvironment::Sandbox,
        Some("production") => pb::PushEnvironment::Production,
        Some(other) => return fail(format!("environment {other}")),
        None => return fail("environment is not text".into()),
    };
    let Some(topic) = text(topic) else {
        return fail("topic is not text".into());
    };
    let updated_ms = match updated_ms {
        Value::Integer(ms) => match u64::try_from(*ms) {
            Ok(ms) => ms,
            Err(_) => return fail(format!("updated_ms {ms}")),
        },
        _ => return fail("updated_ms is not an integer".into()),
    };
    Ok(PushTargetRow {
        device_id: device_id.clone(),
        token,
        environment,
        topic,
        updated_ms,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(device_id: &str, token: &str, environment: pb::PushEnvironment, updated_ms: u64) -> PushTargetRow {
        PushTargetRow {
            device_id: device_id.into(),
            token: token.into(),
            environment,
            topic: "com.marclamy.bastion".into(),
            updated_ms,
        }
    }

    fn store() -> Store {
        Store::open_in_memory(1).expect("the store")
    }

    /// Each environment goes in and comes back as it went in; the column
    /// holds the words of 12.2.
    #[test]
    fn e707b_environment_round_trip() {
        let store = store();
        store
            .put_push_target(&row("p", "aa", pb::PushEnvironment::Production, 3))
            .expect("put");
        store
            .put_push_target(&row("s", "bb", pb::PushEnvironment::Sandbox, 4))
            .expect("put");
        assert_eq!(
            store.push_targets().expect("rows"),
            vec![
                row("p", "aa", pb::PushEnvironment::Production, 3),
                row("s", "bb", pb::PushEnvironment::Sandbox, 4)
            ]
        );
        let words: Vec<String> = store
            .conn
            .prepare("SELECT environment FROM push_target ORDER BY device_id")
            .expect("prepare")
            .query_map([], |r| r.get(0))
            .expect("query")
            .collect::<std::result::Result<_, _>>()
            .expect("words");
        assert_eq!(words, vec!["production".to_string(), "sandbox".to_string()]);
    }

    /// `UNSPECIFIED` writes nothing, and does not replace the row before.
    #[test]
    fn e707b_unspecified_keeps_the_row_before() {
        let store = store();
        store
            .put_push_target(&row("d", "aa", pb::PushEnvironment::Sandbox, 1))
            .expect("put");
        let refused = store.put_push_target(&row("d", "bb", pb::PushEnvironment::Unspecified, 2));
        match refused {
            Err(StoreError::Invalid(text)) => assert!(!text.contains("bb"), "{text}"),
            other => panic!("{other:?}"),
        }
        assert_eq!(
            store.push_targets().expect("rows"),
            vec![row("d", "aa", pb::PushEnvironment::Sandbox, 1)]
        );
    }

    /// `updated_ms` at the largest value that SQLite holds, and one past it.
    #[test]
    fn e707b_updated_ms_limits() {
        let store = store();
        let largest = i64::MAX as u64;
        store
            .put_push_target(&row("d", "aa", pb::PushEnvironment::Sandbox, largest))
            .expect("the largest");
        assert_eq!(store.push_targets().expect("rows")[0].updated_ms, largest);
        assert!(matches!(
            store.put_push_target(&row("d", "bb", pb::PushEnvironment::Sandbox, largest + 1)),
            Err(StoreError::Invalid(_))
        ));
        assert_eq!(store.push_targets().expect("rows")[0].token, "aa");
    }

    /// A value that the schema should not hold is `Corrupt`, and the text
    /// names the device, never the token.
    #[test]
    fn e707b_corrupt_rows() {
        let secret = "ab".repeat(32);
        for (environment, updated_ms) in [("staging", 1i64), ("sandbox", -1)] {
            let store = store();
            store.conn.execute_batch("PRAGMA ignore_check_constraints = ON;").expect("pragma");
            store
                .conn
                .execute(
                    "INSERT INTO push_target VALUES ('dev-1', ?1, ?2, 't', ?3)",
                    params![secret, environment, updated_ms],
                )
                .expect("a bad row");
            match store.push_targets() {
                Err(StoreError::Corrupt(text)) => {
                    assert!(text.contains("dev-1"), "{text}");
                    assert!(!text.contains(&secret[..9]), "{text}");
                }
                other => panic!("{environment} {updated_ms}: {other:?}"),
            }
        }
    }

    /// Writes a row that the schema should not hold, as a hand edit or a
    /// fault of the disk could leave it.
    fn bad_row(store: &Store, device_id: &dyn rusqlite::ToSql, token: &str, environment: &str, updated_ms: i64) {
        store.conn.execute_batch("PRAGMA ignore_check_constraints = ON;").expect("pragma");
        store
            .conn
            .execute(
                "INSERT INTO push_target VALUES (?1, ?2, ?3, 't', ?4)",
                params![device_id, token, environment, updated_ms],
            )
            .expect("a bad row");
        store.conn.execute_batch("PRAGMA ignore_check_constraints = OFF;").expect("pragma");
    }

    /// Notes, point 7: a bad row is set apart with its device named, the
    /// good rows still read, and its removal removes that row only.
    #[test]
    fn e707b_bad_row_is_set_apart() {
        let store = store();
        let secret = "cd".repeat(32);
        store
            .put_push_target(&row("a", "aa", pb::PushEnvironment::Sandbox, 1))
            .expect("put");
        bad_row(&store, &"dev-1", &secret, "staging", 1);
        bad_row(&store, &"dev-2", &secret, "sandbox", -5);
        bad_row(&store, &vec![1u8, 2], &secret, "sandbox", 1);
        let (rows, bad) = store.read_push_targets().expect("read");
        assert_eq!(rows, vec![row("a", "aa", pb::PushEnvironment::Sandbox, 1)]);
        let named: Vec<&str> = bad.iter().map(|bad| bad.device_id.as_str()).collect();
        // SQLite sorts a blob after every text.
        assert_eq!(named, vec!["dev-1", "dev-2", "(a device ID that is not text)"]);
        for bad in &bad {
            let text = format!("{} {bad:?}", bad.error);
            assert!(matches!(bad.error, StoreError::Corrupt(_)), "{text}");
            assert!(text.contains(&bad.device_id) && !text.contains(&secret[..9]), "{text}");
        }
        assert!(store.push_targets().is_err(), "the strict read still refuses");
        for bad in &bad {
            assert!(store.remove_bad_push_target(bad).expect("removed"));
            assert!(!store.remove_bad_push_target(bad).expect("again: nothing"));
        }
        assert_eq!(store.read_push_targets().expect("read").1.len(), 0);
        assert_eq!(store.push_targets().expect("rows").len(), 1);
    }

    /// Notes, point 7: a device that registered again since the bad row was
    /// read keeps its new row.
    #[test]
    fn e707b_bad_row_removal_keeps_a_newer_row() {
        let store = store();
        bad_row(&store, &"d", "aa", "staging", 1);
        let (_, bad) = store.read_push_targets().expect("read");
        store
            .put_push_target(&row("d", "aa", pb::PushEnvironment::Sandbox, 2))
            .expect("registered again");
        assert!(!store.remove_bad_push_target(&bad[0]).expect("nothing"));
        assert_eq!(
            store.push_targets().expect("rows"),
            vec![row("d", "aa", pb::PushEnvironment::Sandbox, 2)]
        );
    }

    /// Notes, point 3: a token of 32 or more shows its first 8 characters;
    /// a shorter one its length alone; the `Debug` of a row uses the same.
    #[test]
    fn e707b_token_in_log() {
        let long = "0123456789abcdef".repeat(4);
        assert_eq!(token_in_log(&long), "01234567…");
        assert_eq!(token_in_log(&long[..32]), "01234567…");
        assert_eq!(token_in_log(&long[..31]), "(31 characters)");
        assert_eq!(token_in_log("0f"), "(2 characters)");
        assert_eq!(token_in_log(""), "(0 characters)");
        let text = format!("{:?}", row("d", "0f", pb::PushEnvironment::Sandbox, 1));
        assert!(!text.contains("0f"), "{text}");
    }

    /// A removal touches the row of its device only.
    #[test]
    fn e707b_removals_touch_one_device() {
        let store = store();
        store
            .put_push_target(&row("a", "aa", pb::PushEnvironment::Sandbox, 1))
            .expect("put");
        store
            .put_push_target(&row("b", "aa", pb::PushEnvironment::Sandbox, 1))
            .expect("put");
        assert!(!store.remove_push_token("c", "aa").expect("no row"));
        assert!(store.remove_push_token("a", "aa").expect("a"));
        assert!(!store.remove_push_token("a", "aa").expect("again: nothing"));
        store.remove_push_target("c").expect("no row: Ok");
        assert_eq!(
            store.push_targets().expect("rows"),
            vec![row("b", "aa", pb::PushEnvironment::Sandbox, 1)]
        );
    }
}
