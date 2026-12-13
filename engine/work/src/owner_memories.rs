//! Explicit notes on one machine. Never include a note in a command receipt,
//! diagnostic, host event or automatic prompt.

use std::collections::HashSet;
use std::fs::File;
use std::io::{Read, Write};
use std::os::fd::OwnedFd;
use std::os::unix::fs::MetadataExt;

use bastion_core::EngineError;
use bastion_core::limits::{IDEA_LIST_BYTES, IDEA_LIST_MAX, IDEA_TEXT_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{ChangeOwnerMemory, ErrorCode, OwnerMemories, OwnerMemory, OwnerMemoryKind, change_owner_memory::Action};
use prost::Message;
use rustix::fs::{Mode, OFlags, openat};

use crate::engine::{Engine, now_ms};
use crate::helpers::{lock, open_folder, write_via_at};

const NAME: &str = "owner-memories.pb";

impl Engine {
    pub(crate) fn list_owner_memories(&self) -> Result<OwnerMemories, EngineError> {
        let _guard = lock(&self.inner.owner_memories);
        let folder = open_folder(&self.paths().state()).map_err(|error| EngineError::internal("open memory folder", error))?;
        read(&folder)
    }

    pub(crate) fn change_owner_memory(&self, change: ChangeOwnerMemory) -> Result<(), EngineError> {
        let _guard = lock(&self.inner.owner_memories);
        let folder = open_folder(&self.paths().state()).map_err(|error| EngineError::internal("open memory folder", error))?;
        let mut list = read(&folder)?;
        apply(&mut list, change)?;
        list.revision = new_id();
        if list.entries.len() > IDEA_LIST_MAX || list.encoded_len() > IDEA_LIST_BYTES {
            return Err(EngineError::new(ErrorCode::LimitExceeded, "Memory is full on this Mac."));
        }
        let bytes = list.encode_to_vec();
        let temp = format!(".{NAME}.{}.tmp", new_id());
        write_via_at(&folder, &temp, NAME, 0o600, |file| file.write_all(&bytes))
            .map_err(|error| EngineError::internal("save memory", error))
    }
}

fn read(folder: &OwnedFd) -> Result<OwnerMemories, EngineError> {
    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK;
    let file = match openat(folder, NAME, flags, Mode::empty()) {
        Err(rustix::io::Errno::NOENT) => return Ok(OwnerMemories::default()),
        Err(error) => return Err(EngineError::internal("open memory", error)),
        Ok(fd) => File::from(fd),
    };
    let meta = file.metadata().map_err(|error| EngineError::internal("inspect memory", error))?;
    let invalid = || EngineError::new(ErrorCode::FailedPrecondition, "The saved memory file is invalid or unreadable.");
    if !meta.is_file() || meta.nlink() != 1 || meta.mode() & 0o077 != 0 || meta.len() > IDEA_LIST_BYTES as u64 {
        return Err(invalid());
    }
    let mut bytes = Vec::new();
    file.take(IDEA_LIST_BYTES as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| EngineError::internal("read memory", error))?;
    if bytes.len() as u64 != meta.len() {
        return Err(invalid());
    }
    let list = OwnerMemories::decode(bytes.as_slice()).map_err(|error| EngineError::internal("decode memory", error))?;
    // A future host may give a note new fields. Never rewrite a file we
    // cannot reproduce, even if this version could read part of it.
    if !is_valid_id(&list.revision) || list.entries.len() > IDEA_LIST_MAX || list.encode_to_vec() != bytes {
        return Err(invalid());
    }
    let mut seen = HashSet::new();
    for note in &list.entries {
        if note.learned_ms == 0 || !seen.insert(&note.memory_id) || normalized(note).as_deref().ok() != Some(note.words.as_str()) {
            return Err(invalid());
        }
    }
    Ok(list)
}

fn normalized(note: &OwnerMemory) -> Result<String, EngineError> {
    if !is_valid_id(&note.memory_id) || note.kind() == OwnerMemoryKind::Unspecified {
        return Err(EngineError::invalid("Choose a valid memory and kind."));
    }
    if note.words.len() > IDEA_TEXT_MAX_BYTES {
        return Err(EngineError::invalid("Shorten the memory."));
    }
    let text = note.words.replace("\r\n", " ").replace(['\r', '\n', '\u{2028}', '\u{2029}'], " ");
    if text.trim().is_empty() || text.chars().any(char::is_control) {
        return Err(EngineError::invalid("Enter one line of text."));
    }
    Ok(text.trim().to_owned())
}

fn position(entries: &[OwnerMemory], id: &str) -> Result<usize, EngineError> {
    if !is_valid_id(id) {
        return Err(EngineError::invalid("Invalid memory ID."));
    }
    entries
        .iter()
        .position(|row| row.memory_id == id)
        .ok_or_else(|| EngineError::not_found("Memory not found."))
}

fn apply(list: &mut OwnerMemories, change: ChangeOwnerMemory) -> Result<(), EngineError> {
    if !change.expected_revision.is_empty() && !is_valid_id(&change.expected_revision) {
        return Err(EngineError::invalid("Invalid memory revision."));
    }
    if change.expected_revision != list.revision {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "Memory changed on this Mac. Review the latest list.",
        ));
    }
    let action = change.action.ok_or_else(|| EngineError::invalid("Choose a memory action."))?;
    if let Action::Remember(note) | Action::Revise(note) = &action
        && note.learned_ms != 0
    {
        return Err(EngineError::invalid("The Mac supplies the date of a memory."));
    }
    if !change.after_id.is_empty() && !matches!(action, Action::Remember(_)) {
        return Err(EngineError::invalid("Only new memories have a position."));
    }
    let entries = &mut list.entries;
    match action {
        Action::ForgetId(id) => {
            entries.remove(position(entries, &id)?);
        }
        Action::Remember(mut note) => {
            note.words = normalized(&note)?;
            if entries.iter().any(|entry| entry.memory_id == note.memory_id) {
                return Err(EngineError::new(ErrorCode::AlreadyExists, "This memory is already saved."));
            }
            let at = if change.after_id.is_empty() {
                0
            } else {
                position(entries, &change.after_id)? + 1
            };
            note.learned_ms = now_ms();
            entries.insert(at, note);
        }
        Action::Revise(note) => {
            let words = normalized(&note)?;
            let index = position(entries, &note.memory_id)?;
            entries[index].kind = note.kind;
            entries[index].words = words;
        }
    }
    Ok(())
}
