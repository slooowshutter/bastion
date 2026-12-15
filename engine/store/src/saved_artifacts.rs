//! An owner-chosen page is kept independently of the workspace folder.
//! A list never reads the HTML column values, even after archive.

use std::collections::HashSet;

use bastion_core::limits::{FILE_LIST_PAGE, FILE_LIST_PAGE_BYTES, FILE_READ_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{
    ReadWorkspaceArtifact, SaveArtifact, SavedArtifact, SavedArtifacts, WorkspaceState, change_saved_artifact::Action,
};
use prost::Message;
use rusqlite::{Transaction, TransactionBehavior, params};
use sha2::{Digest, Sha256};

use crate::{Result, Store, StoreError};

const INDEX: &str = "artifacts.revision";
const META: &str = "artifacts.saved:";
const HTML: &str = "artifacts.content:";

fn stale() -> StoreError {
    StoreError::Refused("The saved pages changed. Refresh them and choose again.".into())
}

fn invalid() -> StoreError {
    StoreError::Corrupt("Invalid saved page metadata.".into())
}

fn keys(entry: &SavedArtifact) -> Result<(String, String)> {
    let source = entry.source.as_ref().ok_or_else(invalid)?;
    if !is_valid_id(&source.workspace_id)
        || !is_valid_id(&entry.saved_id)
        || source.workspace_created_ms == 0
        || source.path.is_empty()
        || entry.saved_ms == 0
        || !(1..=FILE_READ_MAX_BYTES).contains(&entry.bytes)
        || entry.revision.len() != Sha256::output_size() * 2
        || !entry.revision.bytes().all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
    {
        return Err(invalid());
    }
    let id = format!("{}:{}", source.workspace_id, entry.saved_id);
    Ok((format!("{META}{id}"), format!("{HTML}{id}")))
}

pub(crate) fn remove_copies(tx: &Transaction<'_>, workspace_id: &str) -> Result<()> {
    // Deletion also handles old IDs, so do not interpret them as glob patterns.
    let mut removed = 0;
    for prefix in [META, HTML] {
        let start = format!("{prefix}{workspace_id}:");
        let end = format!("{start}{}", char::MAX);
        removed += tx.execute("DELETE FROM engine WHERE key >= ?1 AND key < ?2", params![start, end])?;
    }
    if removed > 0 {
        tx.execute(
            "INSERT OR REPLACE INTO engine (key, value) VALUES (?1, ?2)",
            params![INDEX, new_id()],
        )?;
    }
    Ok(())
}

impl Store {
    fn saved_index(&self) -> Result<SavedArtifacts> {
        let revision = self.engine_value(INDEX)?.unwrap_or_default();
        let mut entries = Vec::new();
        let mut paths = HashSet::new();
        let mut ids = HashSet::new();
        let mut stmt = self.conn().prepare("SELECT key, value FROM engine WHERE key GLOB ?1")?;
        let mut rows = stmt.query([format!("{META}*")])?;
        while let Some(row) = rows.next()? {
            let key: String = row.get(0)?;
            let raw: String = row.get(1)?;
            let (workspace_id, saved_id) = key.strip_prefix(META).and_then(|id| id.split_once(':')).ok_or_else(invalid)?;
            let (workspace_created_ms, path, revision, bytes, saved_ms): (u64, String, String, u64, u64) = serde_json::from_str(&raw)
                .map_err(|error| {
                    StoreError::Corrupt(format!(
                        "Invalid saved page record: {:?} at column {}",
                        error.classify(),
                        error.column()
                    ))
                })?;
            if entries.len() >= FILE_LIST_PAGE || !paths.insert((workspace_id.to_owned(), path.clone())) || !ids.insert(saved_id.to_owned())
            {
                return Err(invalid());
            }
            let source = ReadWorkspaceArtifact {
                workspace_id: workspace_id.to_owned(),
                workspace_created_ms,
                path,
            };
            let saved = SavedArtifact {
                saved_id: saved_id.to_owned(),
                source: Some(source),
                revision,
                bytes,
                saved_ms,
            };
            keys(&saved)?;
            entries.push(saved);
        }
        let list = SavedArtifacts { revision, entries };
        if ((!list.entries.is_empty() || !list.revision.is_empty()) && !is_valid_id(&list.revision))
            || list.encoded_len() > FILE_LIST_PAGE_BYTES
        {
            return Err(invalid());
        }
        Ok(list)
    }

    pub fn saved_artifacts(&self) -> Result<SavedArtifacts> {
        let tx = self.conn().unchecked_transaction()?;
        let mut list = self.saved_index()?;
        tx.commit()?;
        order(&mut list);
        Ok(list)
    }

    // Saving binds the read to the same archive, or to a live workspace (zero).
    // Reading or removing an existing copy works across archive and restore.
    fn check_workspace(&self, source: &ReadWorkspaceArtifact, expected_archive: Option<u64>) -> Result<()> {
        let row = self.workspace(&source.workspace_id)?.ok_or_else(stale)?;
        let ready = row.state() == WorkspaceState::Ready && row.archived_ms == 0;
        let archived = row.state() == WorkspaceState::Archived && row.archived_ms != 0;
        if row.created_ms != source.workspace_created_ms
            || !(ready || archived)
            || expected_archive.is_some_and(|ms| ms != row.archived_ms)
            || row.moved_ms != 0
            || !row.move_id.is_empty()
            || !row.moved_to_host_id.is_empty()
        {
            return Err(stale());
        }
        Ok(())
    }

    pub fn saved_artifact_text(&self, saved: &SavedArtifact) -> Result<String> {
        let tx = self.conn().unchecked_transaction()?;
        if !self.saved_index()?.entries.contains(saved) {
            return Err(stale());
        }
        self.check_workspace(saved.source.as_ref().ok_or_else(invalid)?, None)?;
        let (_, html) = keys(saved)?;
        let content = self.engine_value(&html)?.ok_or_else(invalid)?;
        if content.len() as u64 != saved.bytes || content.contains('\0') {
            return Err(invalid());
        }
        tx.commit()?;
        Ok(content)
    }

    /// The caller has verified the source file and its digest on this Mac.
    pub fn change_saved_artifact(&self, expected: &str, action: &Action, content: Option<&str>, now_ms: u64) -> Result<SavedArtifacts> {
        self.change_copies(expected, action, 0, content, now_ms)
    }

    /// Keep a verified page only if the workspace is still in the reviewed archive.
    pub fn keep_archived_artifact(
        &self,
        expected_revision: &str,
        page: &SaveArtifact,
        archived_ms: u64,
        content: &str,
        now_ms: u64,
    ) -> Result<SavedArtifacts> {
        if archived_ms == 0 {
            return Err(stale());
        }
        self.change_copies(expected_revision, &Action::Save(page.clone()), archived_ms, Some(content), now_ms)
    }

    fn change_copies(
        &self,
        expected: &str,
        action: &Action,
        archived_ms: u64,
        content: Option<&str>,
        now_ms: u64,
    ) -> Result<SavedArtifacts> {
        let tx = Transaction::new_unchecked(self.conn(), TransactionBehavior::Immediate)?;
        let mut list = self.saved_index()?;
        if list.revision != expected {
            return Err(stale());
        }
        list.revision = new_id();
        match action {
            Action::Save(save) => {
                let source = save.source.as_ref().ok_or_else(stale)?;
                self.check_workspace(source, Some(archived_ms))?;
                if list.entries.iter().any(|entry| entry.source == save.source) {
                    return Err(stale());
                }
                let text = content.filter(|text| !text.contains('\0')).ok_or_else(invalid)?;
                let saved = SavedArtifact {
                    saved_id: new_id(),
                    source: save.source.clone(),
                    revision: save.revision.clone(),
                    bytes: text.len() as u64,
                    saved_ms: now_ms,
                };
                let (meta, html) = keys(&saved)?;
                let encoded = serde_json::to_string(&(
                    source.workspace_created_ms,
                    &source.path,
                    &saved.revision,
                    saved.bytes,
                    saved.saved_ms,
                ))
                .map_err(|error| StoreError::Corrupt(format!("Cannot encode saved page: {error}")))?;
                list.entries.push(saved);
                if list.entries.len() > FILE_LIST_PAGE || list.encoded_len() > FILE_LIST_PAGE_BYTES {
                    return Err(StoreError::Full("The saved page list is full on this Mac.".into()));
                }
                tx.execute(
                    "INSERT INTO engine (key, value) VALUES (?1, ?2), (?3, ?4)",
                    params![meta, encoded, html, text],
                )?;
            }
            Action::Remove(saved) => {
                let index = list.entries.iter().position(|entry| entry == saved).ok_or_else(stale)?;
                self.check_workspace(saved.source.as_ref().ok_or_else(invalid)?, None)?;
                let (meta, html) = keys(saved)?;
                tx.execute("DELETE FROM engine WHERE key IN (?1, ?2)", params![meta, html])?;
                list.entries.swap_remove(index);
            }
        }
        self.set_engine_value(INDEX, &list.revision)?;
        tx.commit()?;
        order(&mut list);
        Ok(list)
    }
}

fn order(list: &mut SavedArtifacts) {
    list.entries
        .sort_unstable_by(|a, b| b.saved_ms.cmp(&a.saved_ms).then(a.saved_id.cmp(&b.saved_id)));
}
