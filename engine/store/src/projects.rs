//! Card E16. The tables `project` and `used_name` (CONTRACTS-2.md section 2).
//!
//! The three lists of the settings are JSON arrays of text in one column
//! each. A column that does not hold such an array is `StoreError::Corrupt`.

// The stubs do not use their arguments. Card E16 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;
use pitwall_protocol::pb;

use crate::{Result, Store};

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
}

impl Store {
    /// Every project, in the order of `created_ms`, then of the ID.
    pub fn projects(&self) -> Result<Vec<ProjectRow>> {
        not_built("E16")
    }

    pub fn project(&self, project_id: &str) -> Result<Option<ProjectRow>> {
        not_built("E16")
    }

    /// The project with exactly this main folder.
    pub fn project_by_main_path(&self, main_path: &str) -> Result<Option<ProjectRow>> {
        not_built("E16")
    }

    /// The project whose `origin_url` is exactly this text. An empty text
    /// finds nothing.
    pub fn project_by_origin(&self, origin_url: &str) -> Result<Option<ProjectRow>> {
        not_built("E16")
    }

    /// `Exists` when the ID, the name (without case) or the main folder is
    /// taken: the text says which one. `NotFound` for no such organization.
    pub fn insert_project(&self, project: &ProjectRow) -> Result<()> {
        not_built("E16")
    }

    /// Replaces the name, the organization, the origin, the settings and the
    /// branch prefix. The kind, the main folder and `created_ms` stay.
    /// `NotFound`, or `Exists` for a name that another project has.
    pub fn update_project(&self, project: &ProjectRow) -> Result<()> {
        not_built("E16")
    }

    /// Removes the project and its used names. `NotFound`, or `Refused` when
    /// a workspace of the project exists.
    pub fn remove_project(&self, project_id: &str) -> Result<()> {
        not_built("E16")
    }

    /// True when the project ever used this workspace name.
    pub fn name_used(&self, project_id: &str, name: &str) -> Result<bool> {
        not_built("E16")
    }

    /// Records the name. A second call with the same name does nothing.
    pub fn use_name(&self, project_id: &str, name: &str) -> Result<()> {
        not_built("E16")
    }
}
