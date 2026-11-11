//! Card E17. The tables `workspace` and `intent`, and the port blocks
//! (CONTRACTS-2.md sections 2, 6.1 step 6, and 6.6).
//!
//! A workspace travels as `pb::Workspace`: every field of the message is a
//! column. `state` and `step` are stored as the numbers of the schema, and
//! `error` as its code and its message (code 0: no error, and `error` is
//! `None` when it is read).

// The stubs do not use their arguments. Card E17 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;
use pitwall_protocol::pb;

use crate::{Result, Store};

/// One row of `intent`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IntentRow {
    pub intent_id: String,
    pub kind: String,
    pub subject_id: String,
    pub step: u32,
    pub created_ms: u64,
    /// `None` while the work runs.
    pub done_ms: Option<u64>,
}

impl Store {
    /// Every workspace, in the order of `created_ms`, then of the ID.
    pub fn workspaces(&self) -> Result<Vec<pb::Workspace>> {
        not_built("E17")
    }

    pub fn workspace(&self, workspace_id: &str) -> Result<Option<pb::Workspace>> {
        not_built("E17")
    }

    /// The workspaces of one project, in the same order.
    pub fn workspaces_of(&self, project_id: &str) -> Result<Vec<pb::Workspace>> {
        not_built("E17")
    }

    /// How many workspaces have this state.
    pub fn count_workspaces_in(&self, state: pb::WorkspaceState) -> Result<u32> {
        not_built("E17")
    }

    /// `Exists` for an ID that is taken, `NotFound` for no such project.
    pub fn insert_workspace(&self, workspace: &pb::Workspace) -> Result<()> {
        not_built("E17")
    }

    /// Replaces every column except the ID, the project and `created_ms`.
    /// `NotFound` for no such workspace.
    pub fn update_workspace(&self, workspace: &pb::Workspace) -> Result<()> {
        not_built("E17")
    }

    /// Removes the row. `NotFound` for no such workspace.
    pub fn remove_workspace(&self, workspace_id: &str) -> Result<()> {
        not_built("E17")
    }

    /// Gives the workspace the first free port block and returns its first
    /// port, in one transaction. The blocks start at `PORT_FIRST` and each
    /// has `PORT_BLOCK` ports. A block is free when no workspace has its
    /// first port as `port_base`, except workspaces in the states ARCHIVED
    /// and MOVED. A workspace that has a block already keeps it and gets its
    /// number again. `Full` when the next block would pass `PORT_LAST`.
    /// `NotFound` for no such workspace.
    pub fn take_port_block(&self, workspace_id: &str) -> Result<u32> {
        not_built("E17")
    }

    /// Writes a new intent with a new ID (`pitwall_protocol::ids::new_id`)
    /// and the step 0, and returns the ID.
    pub fn open_intent(&self, kind: &str, subject_id: &str, now_ms: u64) -> Result<String> {
        not_built("E17")
    }

    /// `NotFound` for no such intent.
    pub fn set_intent_step(&self, intent_id: &str, step: u32) -> Result<()> {
        not_built("E17")
    }

    /// Sets `done_ms`. An intent that is closed already keeps its first time.
    /// `NotFound` for no such intent.
    pub fn close_intent(&self, intent_id: &str, now_ms: u64) -> Result<()> {
        not_built("E17")
    }

    /// The intents with no `done_ms`, in the order of `created_ms`, then of the ID.
    pub fn open_intents(&self) -> Result<Vec<IntentRow>> {
        not_built("E17")
    }
}
