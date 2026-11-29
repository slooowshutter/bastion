//! Card E1204. The table `log_setting`: the log level and the retention of
//! each kind of log (CONTRACTS-12.md 10.2). Migration `0013_part12_logs.sql`
//! makes it. The keys are `level`, `keep_days.<kind>` and `keep_mb.<kind>`;
//! their checks are the engine's.

use std::collections::BTreeMap;

use rusqlite::params;

use crate::{Result, Store};

impl Store {
    /// Every row, by key.
    pub fn log_settings(&self) -> Result<BTreeMap<String, String>> {
        let mut statement = self.conn().prepare("SELECT key, value FROM log_setting")?;
        let rows = statement.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Writes these rows in one transaction: a key that is there gets its
    /// new value.
    pub fn set_log_settings(&self, rows: &[(String, String)]) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        for (key, value) in rows {
            tx.execute(
                "INSERT INTO log_setting (key, value) VALUES (?1, ?2)
                 ON CONFLICT (key) DO UPDATE SET value = excluded.value",
                params![key, value],
            )?;
        }
        tx.commit()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use crate::Store;

    #[test]
    fn e1204_log_settings_are_written_replaced_and_read_back() {
        let store = Store::open_in_memory(1).expect("store");
        assert!(store.log_settings().expect("read").is_empty());
        let rows =
            |pairs: &[(&str, &str)]| -> Vec<(String, String)> { pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect() };
        store
            .set_log_settings(&rows(&[("level", "debug"), ("keep_mb.engine_log", "20")]))
            .expect("write");
        store.set_log_settings(&rows(&[("level", "warn")])).expect("replace");
        let read = store.log_settings().expect("read");
        assert_eq!(read.get("level").map(String::as_str), Some("warn"));
        assert_eq!(read.get("keep_mb.engine_log").map(String::as_str), Some("20"));
        assert_eq!(read.len(), 2);
    }
}
