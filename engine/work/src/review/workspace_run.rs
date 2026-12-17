//! One explicitly reviewed command in a new terminal of a verified Git worktree.

use super::{Engine, EngineError, ErrorCode, Ready, commits, failed, is_valid_id, pb, workspace_env};
use bastion_core::limits::DEVICE_COMMAND_MAX_BYTES;
use bastion_term::registry::OpenSpec;
use sha2::{Digest, Sha256};

fn changed() -> EngineError {
    failed(
        ErrorCode::FailedPrecondition,
        "The workspace, branch or project could not be verified. Review Run again.",
    )
}

fn validate(ask: &pb::RunWorkspaceCommand) -> Result<&pb::ReadBranchCommits, EngineError> {
    let target = ask
        .target
        .as_ref()
        .ok_or_else(|| EngineError::invalid("Choose a workspace for Run."))?;
    commits::check_target(target)?;
    if !is_valid_id(&ask.organization_id)
        || (!ask.git_login_id.is_empty() && !is_valid_id(&ask.git_login_id))
        || ask.organization_created_ms == 0
        || ask.project_created_ms == 0
        || ask.port == 0
        || u16::try_from(ask.port).is_err()
        || ask.origin_sha256.len() != Sha256::output_size()
    {
        return Err(EngineError::invalid("Choose a project and its assigned workspace port."));
    }
    let line = &ask.command;
    if line.is_empty() || line.len() > DEVICE_COMMAND_MAX_BYTES || line.trim() != line || line.chars().any(commits::line_control) {
        return Err(EngineError::invalid(
            "Run needs a single command without surrounding spaces or control characters.",
        ));
    }
    Ok(target)
}

impl Engine {
    /// Compare all three rows under one store lock after each worktree check.
    pub(super) async fn confirm_run(&self, ready: &Ready, ask: &pb::RunWorkspaceCommand) -> Result<(), EngineError> {
        commits::check_run_origin(self.tools().map_err(|_| changed())?, ready)
            .await
            .map_err(|_| changed())?;
        let workspace = ready.workspace.clone();
        let project = ready.project.clone();
        let created_ms = ask.organization_created_ms;
        let login = ask.git_login_id.clone();
        let current = self
            .store_blocking(move |engine| {
                engine.store(|store| {
                    Ok(store.workspace(&workspace.workspace_id)?.as_ref() == Some(&workspace)
                        && store.project(&project.project_id)?.as_ref() == Some(&project)
                        && store.organization(&project.organization_id)?.is_some_and(|org| {
                            org.organization_id == project.organization_id && org.created_ms == created_ms && org.git_login_id == login
                        }))
                })
            })
            .await
            .map_err(|_| changed())?;
        if !current {
            return Err(changed());
        }
        Ok(())
    }

    pub(super) async fn reviewed_workspace(&self, ask: &pb::RunWorkspaceCommand) -> Result<Ready, EngineError> {
        let target = validate(ask)?;
        let ready = self.history_workspace(target).await.map_err(|_| changed())?;
        if ready.workspace.port_base != ask.port
            || ready.project.created_ms != ask.project_created_ms
            || ready.project.organization_id != ask.organization_id
            || Sha256::digest(ready.project.origin_url.as_bytes())[..] != ask.origin_sha256[..]
        {
            return Err(changed());
        }

        Ok(ready)
    }

    pub(crate) async fn run_workspace_command(&self, ask: pb::RunWorkspaceCommand) -> Result<pb::TerminalInfo, EngineError> {
        let ready = self.reviewed_workspace(&ask).await?;
        let line = self.archive_line(&ready.workspace.workspace_id);
        let _guard = line.lock().await;
        let before = self.branch_source(&ready).await.map_err(|_| changed())?;
        self.confirm_run(&ready, &ask).await?;
        let terminal = self
            .registry()
            .open(OpenSpec {
                name: "Run".into(),
                cwd: ready.folder.clone(),
                env: workspace_env(self.paths(), &ready.project, &ready.workspace, &ask.git_login_id),
                workspace_id: ready.workspace.workspace_id.clone(),
                ..OpenSpec::default()
            })
            .await
            .map_err(|error| failed(error.code, "The Run terminal could not be opened."))?;

        // The new shell is visible to other clients. Closing it after an
        // asynchronous check could discard input the owner just supplied.
        if self.branch_source(&ready).await.as_ref() != Ok(&before) || self.confirm_run(&ready, &ask).await.is_err() {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "The workspace could not be verified. No command was sent. Check the Run terminal.",
            ));
        }
        let session = self
            .registry()
            .session(&terminal.terminal_id)
            .ok_or_else(|| failed(ErrorCode::TerminalExited, "The Run terminal is no longer open."))?;
        let mut command = ask.command;
        command.push('\n');
        session.first_input(terminal.epoch, command.as_bytes()).await.map_err(|error| {
            failed(
                error.code,
                "The launch could not be confirmed. Check the Run terminal before trying again.",
            )
        })?;
        Ok(terminal)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::ids::new_id;

    fn request() -> pb::RunWorkspaceCommand {
        pb::RunWorkspaceCommand {
            target: Some(pb::ReadBranchCommits {
                workspace_id: new_id(),
                project_id: new_id(),
                workspace_created_ms: 3,
                branch: "my-branch".into(),
                base_branch: "main".into(),
            }),
            organization_id: new_id(),
            organization_created_ms: 1,
            project_created_ms: 2,
            origin_sha256: Sha256::digest(b"").to_vec(),
            port: bastion_core::limits::PORT_FIRST,
            command: "printf '%s' \"$BASTION_PORT\"".into(),
            git_login_id: String::new(),
        }
    }

    #[test]
    fn e4474_run_preserves_one_reviewed_line_and_rejects_ambiguous_text() {
        let mut ask = request();
        assert!(validate(&ask).is_ok());
        for invalid in [
            "",
            " leading",
            "trailing ",
            "\t",
            "a\rb",
            "a\nb",
            "a\0b",
            "a\u{7f}b",
            "a\u{0085}b",
            "a\u{061c}b",
            "a\u{200f}b",
            "a\u{2028}b",
            "a\u{2029}b",
            "a\u{202e}b",
            "a\u{2069}b",
        ] {
            ask.command = invalid.into();
            assert_eq!(validate(&ask).err().map(|e| e.code), Some(ErrorCode::InvalidArgument));
        }
        ask.command = "x".repeat(DEVICE_COMMAND_MAX_BYTES);
        assert!(validate(&ask).is_ok());
        ask.command.pop();
        ask.command.push('é');
        assert!(validate(&ask).is_err());
    }

    #[test]
    fn e4474_run_rejects_incomplete_targets_before_opening() {
        let mut ask = request();
        ask.git_login_id = new_id();
        assert!(validate(&ask).is_ok());
        for edit in [
            |a: &mut pb::RunWorkspaceCommand| a.target = None,
            |a: &mut pb::RunWorkspaceCommand| a.port = 0,
            |a: &mut pb::RunWorkspaceCommand| a.port = u32::from(u16::MAX) + 1,
            |a: &mut pb::RunWorkspaceCommand| a.project_created_ms = 0,
            |a: &mut pb::RunWorkspaceCommand| a.organization_created_ms = 0,
            |a: &mut pb::RunWorkspaceCommand| a.organization_id.clear(),
            |a: &mut pb::RunWorkspaceCommand| a.git_login_id = "unknown".into(),
            |a: &mut pb::RunWorkspaceCommand| a.origin_sha256.clear(),
        ] {
            let mut invalid = ask.clone();
            edit(&mut invalid);
            assert_eq!(validate(&invalid).err().map(|e| e.code), Some(ErrorCode::InvalidArgument));
        }
    }
}
