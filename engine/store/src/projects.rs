//! Card E16. The tables `project` and `used_name` (CONTRACTS-2.md section 2).
//!
//! The three lists of the settings are JSON arrays of text in one column
//! each. A column that does not hold such an array is `StoreError::Corrupt`.

use rusqlite::{OptionalExtension, Row};
use serde_json;

use bastion_protocol::pb;

use crate::{Result, Store, StoreError};

/// The engine entry for this project's private start instructions.
pub fn project_prompt_key(id: &str) -> String {
    format!("project_prompt:{id}")
}

/// One row of `project`. `main_path` never leaves the engine.
#[derive(Debug, Clone, PartialEq)]
pub struct ProjectRow {
    pub project_id: String,
    pub name: String,
    pub organization_id: String,
    /// `Git` or `Folder`. `Unspecified` is refused with `Corrupt`.
    pub kind: pb::ProjectKind,
    pub origin_url: String,
    /// The absolute path of the main folder.
    pub main_path: String,
    pub settings: pb::ProjectSettings,
    pub branch_prefix: String,
    pub created_ms: u64,
    /// Part 30 (CONTRACTS-30.md section 1): the project of Chief's threads.
    /// Set at the insert, and never changed after.
    pub chief: bool,
}

/// A `SELECT` of the raw columns of `project`, with one literal tail. All
/// literals: no SQL is built from a value.
macro_rules! select_projects {
    ($tail:literal) => {
        concat!(
            "SELECT project_id, name, organization_id, kind, origin_url, main_path, \
             base_branch, copy_list, shared_folders, setup_command, rebuildable, \
             branch_prefix, created_ms, chief FROM project ",
            $tail
        )
    };
}

/// The raw columns of `project`, before the JSON lists and the kind are read.
struct RawProject {
    project_id: String,
    name: String,
    organization_id: String,
    kind: String,
    origin_url: String,
    main_path: String,
    base_branch: String,
    copy_list: String,
    shared_folders: String,
    setup_command: String,
    rebuildable: String,
    branch_prefix: String,
    created_ms: i64,
    chief: bool,
}

impl Store {
    /// Every project, in the order of `created_ms`, then of the ID.
    pub fn projects(&self) -> Result<Vec<ProjectRow>> {
        let mut statement = self.conn().prepare(select_projects!("ORDER BY created_ms, project_id"))?;
        let rows = statement.query_map([], read_project)?;
        let mut projects = Vec::new();
        for row in rows {
            projects.push(raw_to_project(row?)?);
        }
        Ok(projects)
    }

    pub fn project(&self, project_id: &str) -> Result<Option<ProjectRow>> {
        self.one_project(select_projects!("WHERE project_id = ?1"), project_id)
    }

    /// The project with exactly this main folder.
    pub fn project_by_main_path(&self, main_path: &str) -> Result<Option<ProjectRow>> {
        self.one_project(select_projects!("WHERE main_path = ?1"), main_path)
    }

    /// Part 30 (CONTRACTS-30.md section 1): the project of Chief's threads,
    /// the oldest one with `chief` set. `None` until `open_chief` made it.
    pub fn chief_project(&self) -> Result<Option<ProjectRow>> {
        let sql = select_projects!("WHERE chief = 1 ORDER BY created_ms, project_id LIMIT 1");
        let raw = self.conn().query_row(sql, [], read_project).optional()?;
        raw.map(raw_to_project).transpose()
    }

    /// The project whose `origin_url` is exactly this text. An empty text
    /// finds nothing.
    pub fn project_by_origin(&self, origin_url: &str) -> Result<Option<ProjectRow>> {
        if origin_url.is_empty() {
            return Ok(None);
        }
        self.one_project(select_projects!("WHERE origin_url = ?1"), origin_url)
    }

    /// `Exists` when the ID, the name (without case) or the main folder is
    /// taken: the text says which one. `NotFound` for no such organization.
    pub fn insert_project(&self, project: &ProjectRow) -> Result<()> {
        let kind = kind_text(project.kind)?;
        let created_ms = to_i64(project.created_ms, "created_ms")?;
        let copy_list = write_list("copy_list", &project.settings.copy_list)?;
        let shared_folders = write_list("shared_folders", &project.settings.shared_folders)?;
        let rebuildable = write_list("rebuildable", &project.settings.rebuildable)?;
        self.conn()
            .execute(
                "INSERT INTO project (project_id, name, organization_id, kind, origin_url, \
                 main_path, base_branch, copy_list, shared_folders, setup_command, rebuildable, \
                 branch_prefix, created_ms, chief) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)",
                rusqlite::params![
                    &project.project_id,
                    &project.name,
                    &project.organization_id,
                    kind,
                    &project.origin_url,
                    &project.main_path,
                    &project.settings.base_branch,
                    copy_list,
                    shared_folders,
                    &project.settings.setup_command,
                    rebuildable,
                    &project.branch_prefix,
                    created_ms,
                    project.chief,
                ],
            )
            .map_err(|error| classify(error, format!("organization {}", project.organization_id)))?;
        Ok(())
    }

    /// Replaces the name, the organization, the origin, the settings and the
    /// branch prefix. The kind, the main folder, `created_ms` and `chief` stay.
    /// `NotFound`, or `Exists` for a name that another project has.
    pub fn update_project(&self, project: &ProjectRow) -> Result<()> {
        let copy_list = write_list("copy_list", &project.settings.copy_list)?;
        let shared_folders = write_list("shared_folders", &project.settings.shared_folders)?;
        let rebuildable = write_list("rebuildable", &project.settings.rebuildable)?;
        let changed = self
            .conn()
            .execute(
                "UPDATE project SET name = ?1, organization_id = ?2, origin_url = ?3, \
                 base_branch = ?4, copy_list = ?5, shared_folders = ?6, setup_command = ?7, \
                 rebuildable = ?8, branch_prefix = ?9 WHERE project_id = ?10",
                rusqlite::params![
                    &project.name,
                    &project.organization_id,
                    &project.origin_url,
                    &project.settings.base_branch,
                    copy_list,
                    shared_folders,
                    &project.settings.setup_command,
                    rebuildable,
                    &project.branch_prefix,
                    &project.project_id,
                ],
            )
            .map_err(|error| classify(error, format!("organization {}", project.organization_id)))?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("project {}", project.project_id)));
        }
        Ok(())
    }

    /// Saves the owner's setup choice and project together, returning whether
    /// its organization changed. Without settings the approval stays as it was.
    pub fn update_project_with_approval(&self, project: &ProjectRow, approve_setup: Option<bool>) -> Result<bool> {
        let tx = self.conn().unchecked_transaction()?;
        // Another client can move the project while its settings are checked.
        let previous = self.project(&project.project_id)?;
        self.update_project(project)?;
        if let Some(approved) = approve_setup {
            let command = if approved { project.settings.setup_command.trim() } else { "" };
            self.approve_setup(&project.project_id, command)?;
        }
        tx.commit()?;
        Ok(previous.is_some_and(|old| old.organization_id != project.organization_id))
    }

    /// Removes the project, its used names and private prompt. `NotFound`, or `Refused` when
    /// a workspace of the project exists.
    pub fn remove_project(&self, project_id: &str) -> Result<()> {
        // The check and the delete are one transaction: a workspace that
        // appears in between must not be left pointing at nothing.
        let tx = self.conn().unchecked_transaction()?;
        let workspaces: i64 = tx.query_row("SELECT count(*) FROM workspace WHERE project_id = ?1", [project_id], |row| {
            row.get(0)
        })?;
        if workspaces > 0 {
            return Err(StoreError::Refused(format!("the project {project_id} still has workspaces")));
        }
        let changed = tx.execute("DELETE FROM project WHERE project_id = ?1", [project_id])?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("project {project_id}")));
        }
        tx.execute("DELETE FROM engine WHERE key = ?1", [project_prompt_key(project_id)])?;
        tx.commit()?;
        Ok(())
    }

    /// True when the project ever used this workspace name.
    pub fn name_used(&self, project_id: &str, name: &str) -> Result<bool> {
        let used: bool = self.conn().query_row(
            "SELECT EXISTS(SELECT 1 FROM used_name WHERE project_id = ?1 AND name = ?2)",
            rusqlite::params![project_id, name],
            |row| row.get(0),
        )?;
        Ok(used)
    }

    /// Records the name. A second call with the same name does nothing.
    pub fn use_name(&self, project_id: &str, name: &str) -> Result<()> {
        self.conn()
            .execute(
                "INSERT OR IGNORE INTO used_name (project_id, name) VALUES (?1, ?2)",
                rusqlite::params![project_id, name],
            )
            .map_err(|error| classify(error, format!("project {project_id}")))?;
        Ok(())
    }

    /// The one row that a literal `SELECT` names, or `None`.
    fn one_project(&self, sql: &str, value: &str) -> Result<Option<ProjectRow>> {
        let raw = self.conn().query_row(sql, [value], read_project).optional()?;
        raw.map(raw_to_project).transpose()
    }
}

/// Reads the raw columns of one `project` row, in the order of `PROJECT_COLUMNS`.
fn read_project(row: &Row<'_>) -> rusqlite::Result<RawProject> {
    Ok(RawProject {
        project_id: row.get(0)?,
        name: row.get(1)?,
        organization_id: row.get(2)?,
        kind: row.get(3)?,
        origin_url: row.get(4)?,
        main_path: row.get(5)?,
        base_branch: row.get(6)?,
        copy_list: row.get(7)?,
        shared_folders: row.get(8)?,
        setup_command: row.get(9)?,
        rebuildable: row.get(10)?,
        branch_prefix: row.get(11)?,
        created_ms: row.get(12)?,
        chief: row.get(13)?,
    })
}

/// Turns the raw columns into a `ProjectRow`, refusing a broken kind, list or time.
fn raw_to_project(raw: RawProject) -> Result<ProjectRow> {
    let kind = match raw.kind.as_str() {
        "git" => pb::ProjectKind::Git,
        "folder" => pb::ProjectKind::Folder,
        other => {
            return Err(StoreError::Corrupt(format!(
                "project.kind holds {other:?}, and the schema allows only 'git' or 'folder'"
            )));
        }
    };
    let created_ms =
        u64::try_from(raw.created_ms).map_err(|_| StoreError::Corrupt(format!("project.created_ms holds {}", raw.created_ms)))?;
    Ok(ProjectRow {
        project_id: raw.project_id,
        name: raw.name,
        organization_id: raw.organization_id,
        kind,
        origin_url: raw.origin_url,
        main_path: raw.main_path,
        settings: pb::ProjectSettings {
            base_branch: raw.base_branch,
            copy_list: read_list("copy_list", &raw.copy_list)?,
            shared_folders: read_list("shared_folders", &raw.shared_folders)?,
            setup_command: raw.setup_command,
            rebuildable: read_list("rebuildable", &raw.rebuildable)?,
        },
        branch_prefix: raw.branch_prefix,
        created_ms,
        chief: raw.chief,
    })
}

/// The text of `kind` in the table. `Unspecified` has no text.
fn kind_text(kind: pb::ProjectKind) -> Result<&'static str> {
    match kind {
        pb::ProjectKind::Git => Ok("git"),
        pb::ProjectKind::Folder => Ok("folder"),
        pb::ProjectKind::Unspecified => Err(StoreError::Corrupt("project.kind is Unspecified".into())),
    }
}

/// `u64` to the `i64` of SQLite. A value that does not fit is corrupt.
fn to_i64(value: u64, column: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("project.{column} does not fit this build: {value}")))
}

/// A list to the JSON text of one column.
fn write_list(column: &str, values: &[String]) -> Result<String> {
    serde_json::to_string(values).map_err(|error| StoreError::Corrupt(format!("project.{column} cannot be written as JSON: {error}")))
}

/// The JSON text of one column back to a list. A column that does not parse
/// is corrupt, and the text names it.
fn read_list(column: &str, text: &str) -> Result<Vec<String>> {
    serde_json::from_str::<Vec<String>>(text)
        .map_err(|error| StoreError::Corrupt(format!("project.{column} is not a JSON array of text: {error}")))
}

/// Tells the errors of a write apart by what SQLite says. A unique or primary
/// key clash is `Exists` with the message of SQLite, which names the column.
/// A missing foreign key is `NotFound`, named by `what`.
fn classify(error: rusqlite::Error, what: String) -> StoreError {
    let extended = error.sqlite_extended_error_code();
    let message = match &error {
        rusqlite::Error::SqliteFailure(_, message) => message.clone(),
        _ => None,
    };
    match extended {
        Some(code) if code == rusqlite::ffi::SQLITE_CONSTRAINT_UNIQUE || code == rusqlite::ffi::SQLITE_CONSTRAINT_PRIMARYKEY => {
            StoreError::Exists(message.unwrap_or(what))
        }
        Some(code) if code == rusqlite::ffi::SQLITE_CONSTRAINT_FOREIGNKEY => StoreError::NotFound(what),
        _ => StoreError::Sql(error),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::ids::new_id;

    fn store() -> Store {
        Store::open_in_memory(1_000).expect("open")
    }

    fn project(store: &Store, name: &str) -> ProjectRow {
        ProjectRow {
            project_id: new_id(),
            name: name.into(),
            organization_id: store.first_organization_id().expect("the first organization"),
            kind: pb::ProjectKind::Git,
            origin_url: format!("https://github.com/acme/{name}.git"),
            main_path: format!("/Users/someone/Code/{name}"),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                copy_list: vec![],
                shared_folders: vec![],
                setup_command: String::new(),
                rebuildable: vec![],
            },
            branch_prefix: "marc/".into(),
            created_ms: 2_000,
            chief: false,
        }
    }

    #[test]
    fn e16_a_list_keeps_a_quote_a_backslash_and_a_non_ascii_character() {
        let store = store();
        let tricky = vec!["a\"b".to_string(), "a\\b".to_string(), "café".into()];
        let mut row = project(&store, "tricky");
        row.settings.copy_list = tricky.clone();
        row.settings.shared_folders = tricky.clone();
        row.settings.rebuildable = tricky.clone();
        store.insert_project(&row).expect("insert");
        let read = store.project(&row.project_id).expect("read").expect("one");
        assert_eq!(read.settings.copy_list, tricky);
        assert_eq!(read.settings.shared_folders, tricky);
        assert_eq!(read.settings.rebuildable, tricky);
    }

    #[test]
    fn e16_a_copy_list_that_is_not_json_reads_as_corrupt() {
        let store = store();
        let organization = store.first_organization_id().expect("organization");
        let id = new_id();
        store
            .conn()
            .execute(
                "INSERT INTO project (project_id, name, organization_id, kind, origin_url, \
                 main_path, base_branch, copy_list, shared_folders, rebuildable, created_ms) \
                 VALUES (?1, 'broken', ?2, 'git', '', '/Users/someone/Code/broken', 'main', \
                 'not json', '[]', '[]', 1)",
                rusqlite::params![&id, &organization],
            )
            .expect("insert by hand");
        assert!(matches!(store.project(&id), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn e16_remove_is_refused_while_a_workspace_exists() {
        let store = store();
        let row = project(&store, "alpha");
        store.insert_project(&row).expect("insert");
        store
            .conn()
            .execute(
                "INSERT INTO workspace (workspace_id, project_id, state, created_ms) \
                 VALUES (?1, ?2, 1, 1)",
                rusqlite::params![new_id(), &row.project_id],
            )
            .expect("workspace by hand");
        assert!(matches!(store.remove_project(&row.project_id), Err(StoreError::Refused(_))));
        assert!(store.project(&row.project_id).expect("read").is_some());
    }

    #[test]
    fn e4498_removing_a_project_erases_only_its_own_prompt() -> Result<()> {
        let store = store();
        let first = project(&store, "alpha");
        let second = project(&store, "beta");
        store.insert_project(&first)?;
        store.insert_project(&second)?;
        let first_key = project_prompt_key(&first.project_id);
        let second_key = project_prompt_key(&second.project_id);
        store.set_engine_value(&first_key, "first")?;
        store.set_engine_value(&second_key, "second")?;
        store.set_engine_value("unrelated", "keep")?;

        store.remove_project(&first.project_id)?;
        assert!(store.project(&first.project_id)?.is_none());
        assert!(store.engine_value(&first_key)?.is_none());
        assert!(store.project(&second.project_id)?.is_some());
        assert_eq!(store.engine_value(&second_key)?.as_deref(), Some("second"));
        assert_eq!(store.engine_value("unrelated")?.as_deref(), Some("keep"));
        Ok(())
    }

    #[test]
    fn e4498_refused_or_missing_projects_keep_their_entries() -> Result<()> {
        let store = store();
        let row = project(&store, "alpha");
        let key = project_prompt_key(&row.project_id);
        store.insert_project(&row)?;
        store.remove_project(&row.project_id)?;
        store.set_engine_value(&key, "keep")?;
        assert!(matches!(store.remove_project(&row.project_id), Err(StoreError::NotFound(_))));
        assert_eq!(store.engine_value(&key)?.as_deref(), Some("keep"));

        store.insert_project(&row)?;
        store.insert_workspace(&pb::Workspace {
            workspace_id: new_id(),
            project_id: row.project_id.clone(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: row.created_ms,
            ..Default::default()
        })?;
        assert!(matches!(store.remove_project(&row.project_id), Err(StoreError::Refused(_))));
        assert_eq!(store.engine_value(&key)?.as_deref(), Some("keep"));
        Ok(())
    }

    #[test]
    fn e4498_failed_prompt_cleanup_rolls_back_project_and_used_names() -> Result<()> {
        let store = store();
        let row = project(&store, "alpha");
        let key = project_prompt_key(&row.project_id);
        store.insert_project(&row)?;
        store.use_name(&row.project_id, "first")?;
        store.set_engine_value(&key, "keep")?;
        store.conn().execute_batch(
            "CREATE TEMP TRIGGER refuse_cleanup BEFORE DELETE ON main.engine
             BEGIN SELECT RAISE(ABORT, 'refused cleanup'); END;",
        )?;
        assert!(matches!(store.remove_project(&row.project_id), Err(StoreError::Sql(_))));
        assert!(store.project(&row.project_id)?.is_some());
        assert!(store.name_used(&row.project_id, "first")?);
        assert_eq!(store.engine_value(&key)?.as_deref(), Some("keep"));
        Ok(())
    }

    #[test]
    fn e4586_failed_approval_rolls_back_the_owner_and_settings() -> Result<()> {
        let store = store();
        let mut original = project(&store, "alpha");
        original.settings.setup_command = "echo old".into();
        store.insert_project(&original)?;
        store.approve_setup(&original.project_id, &original.settings.setup_command)?;
        let mut moved = original.clone();
        moved.organization_id = new_id();
        moved.settings.setup_command = "  echo new  ".into();
        store.insert_organization(&pb::Organization {
            organization_id: moved.organization_id.clone(),
            name: "Work".into(),
            ..Default::default()
        })?;
        store.conn().execute_batch(
            "CREATE TEMP TRIGGER refuse_approval BEFORE UPDATE OF setup_approved ON main.project
             BEGIN SELECT RAISE(ABORT, 'refused approval'); END;",
        )?;
        assert!(matches!(
            store.update_project_with_approval(&moved, Some(true)),
            Err(StoreError::Sql(_))
        ));
        assert_eq!(store.project(&original.project_id)?.as_ref(), Some(&original));
        assert_eq!(store.approved_setup(&original.project_id)?, "echo old");

        store.conn().execute_batch("DROP TRIGGER refuse_approval;")?;
        assert!(store.update_project_with_approval(&moved, Some(true))?);
        assert_eq!(store.project(&moved.project_id)?.as_ref(), Some(&moved));
        assert!(!store.update_project_with_approval(&moved, None)?);
        assert_eq!(store.approved_setup(&moved.project_id)?, "echo new");
        assert!(!store.update_project_with_approval(&moved, Some(false))?);
        assert_eq!(store.approved_setup(&moved.project_id)?, "");
        Ok(())
    }
}
