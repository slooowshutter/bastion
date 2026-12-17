//! Private, owner-reviewed instructions. No project file or chat message supplies this setting.

use base64::{Engine as _, engine::general_purpose::STANDARD};
use bastion_agent::tools::Family;
use bastion_core::{
    EngineError,
    limits::{MAX_MESSAGE_FRAME, SUBAGENT_PROMPT_MAX_BYTES},
};
use bastion_protocol::{
    ids::{is_valid_id, new_id},
    pb::{ErrorCode, ProjectKind, ProjectPrompt, ReadProjectPrompt, SetProjectPrompt, Workspace},
};
use bastion_store::{ProjectRow, Result as StoreResult, Store, StoreError, projects::project_prompt_key as key};
use prost::Message;
use sha2::{Digest, Sha256};

use crate::engine::Engine;

fn changed() -> StoreError {
    StoreError::Refused("The project or its instructions changed. Load them again.".into())
}

fn corrupt() -> StoreError {
    StoreError::Corrupt("the saved project instructions are damaged or from a newer engine".into())
}

// A store error can include a path or a malformed value.
fn private_error(error: EngineError) -> EngineError {
    if error.code == ErrorCode::Internal {
        EngineError::new(error.code, "Unable to verify the stored project instructions.")
    } else {
        error
    }
}

fn valid_text(text: &str) -> bool {
    text.is_empty()
        || (text.len() <= SUBAGENT_PROMPT_MAX_BYTES
            && !text.trim().is_empty()
            && !text.chars().any(|c| {
                (c.is_control() && !matches!(c, '\n' | '\t'))
                    || matches!(c, '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
            }))
}

fn valid_target(target: &ReadProjectPrompt) -> bool {
    is_valid_id(&target.project_id)
        && is_valid_id(&target.organization_id)
        && [target.project_created_ms, target.organization_created_ms]
            .into_iter()
            .all(|ms| ms > 0 && i64::try_from(ms).is_ok())
        && target.origin_sha256.len() == Sha256::output_size()
}

fn target_of(store: &Store, project: &ProjectRow) -> StoreResult<ReadProjectPrompt> {
    if project.chief || !matches!(project.kind, ProjectKind::Git | ProjectKind::Folder) {
        return Err(changed());
    }
    let owner = store.organization(&project.organization_id)?.ok_or_else(changed)?;
    let target = ReadProjectPrompt {
        project_id: project.project_id.clone(),
        project_created_ms: project.created_ms,
        organization_id: owner.organization_id,
        organization_created_ms: owner.created_ms,
        origin_sha256: Sha256::digest(project.origin_url.as_bytes()).to_vec(),
    };
    if !valid_target(&target) {
        return Err(changed());
    }
    Ok(target)
}

fn saved(store: &Store, project_id: &str) -> StoreResult<Option<ProjectPrompt>> {
    let Some(encoded) = store.engine_value(&key(project_id))? else {
        return Ok(None);
    };
    if encoded.len() > base64::encoded_len(MAX_MESSAGE_FRAME, true).ok_or_else(corrupt)? {
        return Err(corrupt());
    }
    let bytes = STANDARD.decode(encoded).map_err(|_| corrupt())?;
    let prompt = ProjectPrompt::decode(bytes.as_slice()).map_err(|_| corrupt())?;
    let target = prompt.target.as_ref().ok_or_else(corrupt)?;
    if !valid_target(target)
        || target.project_id != project_id
        || !is_valid_id(&prompt.revision)
        || !valid_text(&prompt.text)
        || prompt.encode_to_vec() != bytes
    {
        return Err(corrupt());
    }
    Ok(Some(prompt))
}

fn read(store: &Store, target: ReadProjectPrompt) -> StoreResult<ProjectPrompt> {
    if !valid_target(&target) {
        return Err(StoreError::Invalid("Choose a project and its organization.".into()));
    }
    let project = store.project(&target.project_id)?.ok_or_else(changed)?;
    if target_of(store, &project)? != target {
        return Err(changed());
    }
    if let Some(prompt) = saved(store, &target.project_id)?
        && prompt.target.as_ref() == Some(&target)
    {
        return Ok(prompt);
    }
    Ok(ProjectPrompt {
        target: Some(target),
        ..Default::default()
    })
}

fn set(store: &Store, change: SetProjectPrompt) -> StoreResult<()> {
    if !valid_text(&change.text) || (!change.expected_revision.is_empty() && !is_valid_id(&change.expected_revision)) {
        return Err(StoreError::Invalid("Check the project instructions and revision.".into()));
    }
    let target = change.target.ok_or_else(|| StoreError::Invalid("Choose a project.".into()))?;
    let key = key(&target.project_id);
    let mut prompt = read(store, target)?;
    if prompt.revision != change.expected_revision {
        return Err(changed());
    }
    if prompt.text == change.text {
        return Err(StoreError::Invalid("The project instructions are unchanged.".into()));
    }
    prompt.text = change.text;
    prompt.revision = new_id();
    store.set_engine_value(&key, &STANDARD.encode(prompt.encode_to_vec()))
}

/// Keep the ordinary instruction for the journal even when the wire text differs.
#[derive(Default)]
pub(super) struct StartInstructions {
    pub(super) base: String,
    pub(super) with_project: Option<String>,
}

impl StartInstructions {
    pub(super) fn live(self) -> String {
        self.with_project.unwrap_or(self.base)
    }
}

impl Engine {
    pub(crate) fn read_project_prompt(&self, target: ReadProjectPrompt) -> Result<ProjectPrompt, EngineError> {
        self.store(|store| read(store, target)).map_err(private_error)
    }

    pub(crate) fn set_project_prompt(&self, change: SetProjectPrompt) -> Result<(), EngineError> {
        self.store(|store| set(store, change)).map_err(private_error)
    }

    /// Called on the blocking worker at the ordinary start-instruction boundary.
    pub(super) fn start_instructions(
        &self,
        project: &ProjectRow,
        workspace: &Workspace,
        family: Option<Family>,
    ) -> Result<StartInstructions, EngineError> {
        let base = self.instruction_of(project, workspace, family);
        let mut instructions = StartInstructions { base, with_project: None };
        if project.chief {
            return Ok(instructions);
        }
        let text = self
            .store(|store| {
                let Some(prompt) = saved(store, &project.project_id)? else {
                    return Ok(None);
                };
                if prompt.text.is_empty() || prompt.target.as_ref() != Some(&target_of(store, project)?) {
                    return Ok(None);
                }
                let current = store.workspace(&workspace.workspace_id)?.ok_or_else(changed)?;
                if current.project_id != project.project_id
                    || current.created_ms != workspace.created_ms
                    || current.state != workspace.state
                    || store.project(&project.project_id)?.as_ref() != Some(project)
                {
                    return Err(changed());
                }
                Ok(Some(prompt.text))
            })
            .map_err(private_error)?;
        if let Some(text) = text {
            instructions.with_project = Some(format!("{}\n\nProject instructions:\n{text}", instructions.base));
        }
        Ok(instructions)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> StoreResult<(Store, ProjectRow, ReadProjectPrompt)> {
        let store = Store::open_in_memory(1_000)?;
        let project = ProjectRow {
            project_id: new_id(),
            name: "Calendar".into(),
            organization_id: store.first_organization_id()?,
            kind: ProjectKind::Folder,
            origin_url: String::new(),
            main_path: "/fixture".into(),
            settings: Default::default(),
            branch_prefix: String::new(),
            created_ms: 2_000,
            chief: false,
        };
        store.insert_project(&project)?;
        let target = target_of(&store, &project)?;
        Ok((store, project, target))
    }

    #[test]
    fn e4492_text_is_exact_with_a_byte_budget() {
        assert!(valid_text(""));
        assert!(valid_text(" \n\tUse the guide.\t\n "));
        assert!(!valid_text("\n \t"));
        for bad in ['\r', '\0', '\u{85}', '\u{61c}', '\u{200f}', '\u{202d}', '\u{2068}'] {
            assert!(!valid_text(&format!("a{bad}b")));
        }
        let exact = format!("{}é", "a".repeat(SUBAGENT_PROMPT_MAX_BYTES - "é".len()));
        assert!(valid_text(&exact));
        assert!(!valid_text(&(exact + "b")));
    }

    #[test]
    fn e4492_a_clear_keeps_a_revision_and_chief_never_has_a_prompt() -> StoreResult<()> {
        let (store, mut project, target) = fixture()?;
        let empty = read(&store, target.clone())?;
        assert!(empty.text.is_empty() && empty.revision.is_empty());
        let mut change = SetProjectPrompt {
            target: Some(target.clone()),
            text: "  Use the guide.\t\n".into(),
            expected_revision: String::new(),
        };
        set(&store, change.clone())?;
        let saved = read(&store, target.clone())?;
        assert_eq!(change.text, saved.text);
        change.expected_revision = saved.revision.clone();
        assert!(set(&store, change.clone()).is_err());
        change.text.clear();
        set(&store, change)?;
        let cleared = read(&store, target)?;
        assert!(cleared.text.is_empty() && is_valid_id(&cleared.revision));
        assert_ne!(cleared.revision, saved.revision);
        project.chief = true;
        assert!(target_of(&store, &project).is_err());
        Ok(())
    }

    #[test]
    fn e4492_an_earlier_verified_identity_never_supplies_the_current_setting() -> StoreResult<()> {
        let (store, _, target) = fixture()?;
        let key = key(&target.project_id);
        for alter in [
            |row: &mut ReadProjectPrompt| row.project_created_ms += 1,
            |row: &mut ReadProjectPrompt| row.organization_id = new_id(),
            |row: &mut ReadProjectPrompt| row.organization_created_ms += 1,
            |row: &mut ReadProjectPrompt| row.origin_sha256 = Sha256::digest(b"other").to_vec(),
        ] {
            let mut previous = target.clone();
            alter(&mut previous);
            let old = ProjectPrompt {
                target: Some(previous.clone()),
                revision: new_id(),
                text: "Earlier instructions".into(),
            };
            store.set_engine_value(&key, &STANDARD.encode(old.encode_to_vec()))?;
            assert!(read(&store, previous).is_err());
            let now = read(&store, target.clone())?;
            assert!(now.text.is_empty() && now.revision.is_empty());
            assert_eq!(saved(&store, &target.project_id)?, Some(old));
        }
        Ok(())
    }

    #[test]
    fn e4492_corrupt_values_are_neither_applied_nor_replaced() -> StoreResult<()> {
        let (store, _, target) = fixture()?;
        let key = key(&target.project_id);
        let change = SetProjectPrompt {
            target: Some(target.clone()),
            text: "Replacement".into(),
            expected_revision: String::new(),
        };
        let row = ProjectPrompt {
            target: Some(target.clone()),
            revision: new_id(),
            text: "Old".into(),
        };
        let mut damaged = vec!["invalid!".into(), STANDARD.encode([])];
        let mut foreign = target.clone();
        foreign.project_id = new_id();
        for bad in [
            ProjectPrompt {
                target: None,
                ..row.clone()
            },
            ProjectPrompt {
                target: Some(foreign),
                ..row.clone()
            },
            ProjectPrompt {
                revision: String::new(),
                ..row.clone()
            },
            ProjectPrompt { text: "\r".into(), ..row },
        ] {
            damaged.push(STANDARD.encode(bad.encode_to_vec()));
        }
        for encoded in damaged {
            store.set_engine_value(&key, &encoded)?;
            assert!(read(&store, target.clone()).is_err());
            assert!(set(&store, change.clone()).is_err());
            assert_eq!(store.engine_value(&key)?, Some(encoded));
        }
        Ok(())
    }
}
