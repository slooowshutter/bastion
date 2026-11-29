//! Card E1101. The table `voice_settings`: the music step and the voice of
//! the agent of this host, one row (CONTRACTS-11.md 2.1, section 5).
//! Migration `0009_part11.sql` makes it.
//!
//! The checks of the values are the engine's; the `CHECK` of `music`
//! refuses anything but the four steps.

use bastion_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store};

impl Store {
    /// The stored settings, with `stored` true. `None`: none stored yet.
    pub fn voice_settings(&self) -> Result<Option<pb::VoiceSettings>> {
        Ok(self
            .conn
            .query_row("SELECT music, voice_id, voice_name FROM voice_settings WHERE one = 1", [], |row| {
                Ok(pb::VoiceSettings {
                    music: row.get(0)?,
                    voice_id: row.get(1)?,
                    voice_name: row.get(2)?,
                    stored: true,
                })
            })
            .optional()?)
    }

    /// Replaces the three settings at `updated_ms` (the last write wins),
    /// and answers them as stored.
    pub fn set_voice_settings(&self, music: &str, voice_id: &str, voice_name: &str, updated_ms: i64) -> Result<pb::VoiceSettings> {
        self.conn.execute(
            "INSERT INTO voice_settings (one, music, voice_id, voice_name, updated_ms) VALUES (1, ?1, ?2, ?3, ?4)
             ON CONFLICT (one) DO UPDATE SET music = ?1, voice_id = ?2, voice_name = ?3, updated_ms = ?4",
            params![music, voice_id, voice_name, updated_ms],
        )?;
        Ok(pb::VoiceSettings {
            music: music.to_string(),
            voice_id: voice_id.to_string(),
            voice_name: voice_name.to_string(),
            stored: true,
        })
    }
}
