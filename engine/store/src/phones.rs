//! Part 26 (CONTRACTS-26.md section 5): the `phone_bridge` table of migration
//! `0031_phone_bridge.sql`.

use rusqlite::params;

use crate::{Result, Store, StoreError};

/// One row of `phone_bridge`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PhoneBridgeRow {
    pub device_id: String,
    pub name: String,
    pub capabilities: Vec<String>,
    pub paired_ms: u64,
    pub seen_ms: u64,
}

const PHONE_COLUMNS: &str = "device_id, name, capabilities, paired_ms, seen_ms";

fn u64_of(value: i64, column: &str) -> Result<u64> {
    u64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{column} does not fit a u64: {value}")))
}

fn i64_of(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what} does not fit an integer: {value}")))
}

fn phone_of(row: &rusqlite::Row<'_>) -> Result<PhoneBridgeRow> {
    let caps_raw: String = row.get("capabilities")?;
    let paired_ms: i64 = row.get("paired_ms")?;
    let seen_ms: i64 = row.get("seen_ms")?;
    Ok(PhoneBridgeRow {
        device_id: row.get("device_id")?,
        name: row.get("name")?,
        capabilities: crate::chats::list_of(&caps_raw, "capabilities")?,
        paired_ms: u64_of(paired_ms, "paired_ms")?,
        seen_ms: u64_of(seen_ms, "seen_ms")?,
    })
}

impl Store {
    /// Every registered phone, by name with no case.
    pub fn phone_bridges(&self) -> Result<Vec<PhoneBridgeRow>> {
        let sql = format!("SELECT {PHONE_COLUMNS} FROM phone_bridge ORDER BY name COLLATE NOCASE");
        let mut stmt = self.conn().prepare(&sql)?;
        stmt.query_and_then([], phone_of)?.collect()
    }

    /// Insert or replace a registered phone row.
    pub fn upsert_phone_bridge(&self, row: &PhoneBridgeRow) -> Result<()> {
        let capabilities = serde_json::to_string(&row.capabilities).map_err(|e| StoreError::Corrupt(e.to_string()))?;
        let paired_ms = i64_of(row.paired_ms, "paired_ms")?;
        let seen_ms = i64_of(row.seen_ms, "seen_ms")?;
        let result = self.conn().execute(
            "INSERT INTO phone_bridge (device_id, name, capabilities, paired_ms, seen_ms)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(device_id) DO UPDATE SET
               name = excluded.name,
               capabilities = excluded.capabilities,
               seen_ms = excluded.seen_ms",
            params![row.device_id, row.name, capabilities, paired_ms, seen_ms],
        );
        match result {
            Ok(_) => Ok(()),
            Err(rusqlite::Error::SqliteFailure(code, _))
                if code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_UNIQUE
                    || code.extended_code == rusqlite::ffi::SQLITE_CONSTRAINT_PRIMARYKEY =>
            {
                Err(StoreError::Exists(format!("a phone named {}", row.name)))
            }
            Err(error) => Err(StoreError::Sql(error)),
        }
    }

    /// Update `seen_ms` for a phone row.
    pub fn set_phone_seen(&self, device_id: &str, seen_ms: u64) -> Result<()> {
        let seen_ms = i64_of(seen_ms, "seen_ms")?;
        self.conn().execute(
            "UPDATE phone_bridge SET seen_ms = ?1 WHERE device_id = ?2",
            params![seen_ms, device_id],
        )?;
        Ok(())
    }

    /// Remove a phone row. Returns true when a row was deleted.
    pub fn remove_phone_bridge(&self, device_id: &str) -> Result<bool> {
        let count = self
            .conn()
            .execute("DELETE FROM phone_bridge WHERE device_id = ?1", params![device_id])?;
        Ok(count > 0)
    }
}
