//! Card E15. The tables `engine`, `organization`, `agent_account` and
//! `git_login` (CONTRACTS-2.md section 2, and 3.1 for the names).
//!
//! A name is unique without case: the schema says so, and a clash is
//! `StoreError::Exists` with the name in its text. This file checks no other
//! rule of a name: the command handlers do that.

// The stubs do not use their arguments. Card E15 removes this line.
#![allow(unused_variables)]

use pitwall_core::not_built;
use pitwall_protocol::pb;

use crate::{Result, Store};

/// One row of `git_login`. Whether the login works is not stored: `gh` knows.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GitLoginRow {
    pub git_login_id: String,
    pub name: String,
    pub created_ms: u64,
}

impl Store {
    /// A value of the table `engine`, for example `host_id`.
    pub fn engine_value(&self, key: &str) -> Result<Option<String>> {
        not_built("E15")
    }

    /// Sets a value of the table `engine`, new or not.
    pub fn set_engine_value(&self, key: &str, value: &str) -> Result<()> {
        not_built("E15")
    }

    /// Adds 1 to the value `starts` (a missing one counts as 0) and returns
    /// the new number, in one transaction.
    pub fn count_start(&self) -> Result<u64> {
        not_built("E15")
    }

    /// Every organization with its accounts in the order of `position`. The
    /// organizations are in the order of `created_ms`, then of their ID.
    pub fn organizations(&self) -> Result<Vec<pb::Organization>> {
        not_built("E15")
    }

    /// `None` when there is none with that ID.
    pub fn organization(&self, organization_id: &str) -> Result<Option<pb::Organization>> {
        not_built("E15")
    }

    /// The first one of `organizations()`. A store always has one.
    pub fn first_organization(&self) -> Result<pb::Organization> {
        not_built("E15")
    }

    /// A new organization, with its accounts. `Exists` when the ID or the
    /// name is taken. `NotFound` when `git_login_id` is not empty and names
    /// no login. An empty `git_login_id` is stored as NULL.
    pub fn insert_organization(&self, organization: &pb::Organization) -> Result<()> {
        not_built("E15")
    }

    /// Replaces the name, the login, the git identity and the whole list of
    /// accounts (their `position` is their place in the list), in one
    /// transaction. `created_ms` stays. `NotFound` for no such organization
    /// or login, `Exists` for a name that another organization has.
    pub fn update_organization(&self, organization: &pb::Organization) -> Result<()> {
        not_built("E15")
    }

    /// Every login, in the order of `created_ms`, then of the ID.
    pub fn git_logins(&self) -> Result<Vec<GitLoginRow>> {
        not_built("E15")
    }

    pub fn git_login(&self, git_login_id: &str) -> Result<Option<GitLoginRow>> {
        not_built("E15")
    }

    /// `Exists` when the ID or the name is taken.
    pub fn insert_git_login(&self, login: &GitLoginRow) -> Result<()> {
        not_built("E15")
    }

    /// The organizations that use this login, in the order of `organizations()`.
    pub fn organizations_of_login(&self, git_login_id: &str) -> Result<Vec<pb::Organization>> {
        not_built("E15")
    }
}
