//! Card S3201. The table `project_icon` (CONTRACTS-32.md section 11): the
//! icon that the host keeps for a project. The engine checks a pick and its
//! image before it writes them (card E3201); the store only keeps them.

use rusqlite::OptionalExtension;

use bastion_protocol::pb;

use crate::{Result, Store, StoreError};

impl Store {
    /// The icon of the project, with an empty `file_pick` (it comes from the
    /// project file, not the store). All empty when the project has none.
    pub fn project_icon(&self, project_id: &str) -> Result<pb::ProjectIcon> {
        let row = self
            .conn()
            .query_row(
                "SELECT pick, source, image, looked_ms FROM project_icon WHERE project_id = ?1",
                [project_id],
                |row| {
                    Ok((
                        row.get::<_, String>(0)?,
                        row.get::<_, String>(1)?,
                        row.get::<_, Vec<u8>>(2)?,
                        row.get::<_, i64>(3)?,
                    ))
                },
            )
            .optional()?;
        let Some((pick, source, image, looked_ms)) = row else {
            return Ok(pb::ProjectIcon::default());
        };
        let looked_ms = u64::try_from(looked_ms).map_err(|_| StoreError::Corrupt(format!("project_icon.looked_ms {looked_ms}")))?;
        Ok(pb::ProjectIcon {
            pick,
            source,
            image,
            looked_ms,
            file_pick: String::new(),
        })
    }

    /// Writes the icon of the project, all but `file_pick`. `NotFound` for
    /// no such project.
    pub fn set_project_icon(&self, project_id: &str, icon: &pb::ProjectIcon) -> Result<()> {
        let looked_ms =
            i64::try_from(icon.looked_ms).map_err(|_| StoreError::Corrupt(format!("project_icon.looked_ms {}", icon.looked_ms)))?;
        let exists: bool = self
            .conn()
            .query_row("SELECT EXISTS(SELECT 1 FROM project WHERE project_id = ?1)", [project_id], |row| {
                row.get(0)
            })?;
        if !exists {
            return Err(StoreError::NotFound(format!("project {project_id}")));
        }
        self.conn().execute(
            "INSERT INTO project_icon (project_id, pick, source, image, looked_ms) VALUES (?1, ?2, ?3, ?4, ?5) \
             ON CONFLICT (project_id) DO UPDATE SET pick = ?2, source = ?3, image = ?4, looked_ms = ?5",
            rusqlite::params![project_id, &icon.pick, &icon.source, &icon.image, looked_ms],
        )?;
        Ok(())
    }

    /// The bytes of the images of every project but this one: with the new
    /// image, at most `PROJECTS_ICONS_TOTAL_MAX_BYTES` (section 5).
    pub fn project_icons_bytes_except(&self, project_id: &str) -> Result<u64> {
        let total: i64 = self.conn().query_row(
            "SELECT COALESCE(SUM(length(image)), 0) FROM project_icon WHERE project_id != ?1",
            [project_id],
            |row| row.get(0),
        )?;
        u64::try_from(total).map_err(|_| StoreError::Corrupt(format!("project_icon total {total}")))
    }
}
