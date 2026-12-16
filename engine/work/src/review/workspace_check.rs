//! A Mac owner can check one reviewed revision. No command text or output
//! goes to the results table, a terminal, a chat or a diagnostic.

use super::{Engine, EngineError, ErrorCode, Outcome, Path, Ready, commits, failed, git, pb, workspace_env};
use crate::engine::now_ms;
use crate::helpers::{blocking, login_shell};
use crate::tools;
use bastion_core::limits::{COMMAND_RESULT_TTL, TOOL_TIMEOUT};
use bastion_store::terminals::CheckClaim;
use prost::Message;
use std::time::Duration;

fn invalid() -> EngineError {
    EngineError::invalid("Choose a workspace, revision and command for Check.")
}

fn changed() -> EngineError {
    failed(
        ErrorCode::FailedPrecondition,
        "The workspace or revision could not be verified. Review Check again.",
    )
}

fn unconfirmed() -> EngineError {
    failed(
        ErrorCode::ToolFailed,
        "Check completion could not be confirmed. Inspect the workspace before trying again.",
    )
}

fn receipt(id: &str, result: Outcome) -> Vec<u8> {
    pb::CommandResult {
        command_id: id.into(),
        result: Some(result),
    }
    .encode_to_vec()
}

fn replay(id: &str, bytes: &[u8]) -> Result<Outcome, EngineError> {
    let saved = pb::CommandResult::decode(bytes).map_err(|_| unconfirmed())?;
    if saved.command_id != id {
        return Err(unconfirmed());
    }
    saved.result.ok_or_else(unconfirmed)
}

async fn launch(shell: &Path, command: &str, folder: &Path, env: &git::Env, timeout: Duration) -> Result<(), EngineError> {
    let ran = tools::run(shell, &["-l", "-c", command], folder, env, timeout)
        .await
        .map_err(|_| unconfirmed())?;
    // ToolRun::ok includes output in its error. Only the exit status is public here.
    match ran.status {
        Some(0) => Ok(()),
        Some(_) => Err(failed(
            ErrorCode::ToolFailed,
            "The check command failed. Inspect the workspace before trying again.",
        )),
        None => Err(unconfirmed()),
    }
}

impl Engine {
    /// The outer command lane has already checked the caller and joined live duplicates.
    /// Keep an unconfirmed receipt across a crash or a failure to persist the real result.
    pub(crate) async fn check_workspace_command(&self, command_id: &str, ask: pb::CheckWorkspaceCommand) -> Result<Outcome, EngineError> {
        let id = command_id.to_owned();
        let claim = self
            .store_blocking(move |engine| {
                let pending = receipt(&id, Outcome::Error(unconfirmed().to_pb()));
                engine.store(|store| store.reserve_check_result(id, now_ms(), COMMAND_RESULT_TTL.as_millis() as u64, pending))
            })
            .await
            .map_err(|_| unconfirmed())?;
        let reservation = match claim {
            CheckClaim::Stored(bytes) => return replay(command_id, &bytes),
            CheckClaim::Reserved(reservation) => reservation,
        };
        let (result, checked) = match self.check_revision(ask).await {
            Ok(verified) => (Outcome::Done(pb::Done {}), Some(verified)),
            Err(error) => (Outcome::Error(error.to_pb()), None),
        };
        let bytes = receipt(command_id, result.clone());
        self.store_blocking(move |engine| engine.store(|store| store.finish_check_result(reservation, now_ms(), &bytes)))
            .await
            .map_err(|_| unconfirmed())?;
        if let Some((ready, head)) = checked {
            self.inner.activity.checked(&ready, head);
        }
        Ok(result)
    }

    async fn check_revision(&self, ask: pb::CheckWorkspaceCommand) -> Result<(Ready, String), EngineError> {
        let run = ask.run.as_ref().ok_or_else(invalid)?;
        if ask.head.len() != ask.base.len() || commits::oid(&ask.head).is_err() || commits::oid(&ask.base).is_err() {
            return Err(invalid());
        }
        let ready = self.reviewed_workspace(run).await.map_err(|error| {
            if error.code == ErrorCode::InvalidArgument {
                invalid()
            } else {
                changed()
            }
        })?;
        let line = self.archive_line(&ready.workspace.workspace_id);
        let _guard = line.lock().await;
        let shell = blocking(login_shell).await.map_err(|_| unconfirmed())?;
        let mut env = workspace_env(self.paths(), &ready.project, &ready.workspace, &run.git_login_id);
        let home = self.inner.options.home.to_str().ok_or_else(changed)?;
        env.push(("HOME".into(), home.into()));
        env.push(("ZDOTDIR".into(), home.into()));
        let before = self.check_source(&ready, run, &ask).await?;
        launch(&shell, &run.command, &ready.folder, &env, TOOL_TIMEOUT).await?;
        if self.check_source(&ready, run, &ask).await? != before {
            return Err(changed());
        }
        Ok((ready, ask.head))
    }

    async fn check_source(
        &self,
        ready: &Ready,
        run: &pb::RunWorkspaceCommand,
        ask: &pb::CheckWorkspaceCommand,
    ) -> Result<(commits::Source, (u64, u64)), EngineError> {
        let source = self.branch_source(ready).await.map_err(|_| changed())?;
        if !source.matches(ask) {
            return Err(changed());
        }
        let main_path = Path::new(&ready.project.main_path);
        let main = commits::directory(main_path).await.map_err(|_| changed())?;
        let tools = self.tools().map_err(|_| changed())?;
        if git::uncommitted(tools, &ready.folder, &commits::local_env())
            .await
            .map_err(|_| changed())?
            != 0
        {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "Check requires a clean working tree. Review workspace changes.",
            ));
        }
        self.confirm_run(ready, run).await.map_err(|_| changed())?;
        // A concurrent commit can leave status clean while changing what the shell would check.
        if commits::directory(main_path).await.map_err(|_| changed())? != main
            || self.branch_source(ready).await.map_err(|_| changed())? != source
        {
            return Err(changed());
        }
        Ok((source, main))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::ids::new_id;

    #[test]
    fn e4528_an_unfinished_or_corrupt_result_never_becomes_a_new_check() {
        let id = new_id();
        let pending = Outcome::Error(unconfirmed().to_pb());
        let saved = receipt(&id, pending.clone());
        assert_eq!(replay(&id, &saved), Ok(pending));
        assert_eq!(replay(&new_id(), &saved), Err(unconfirmed()));
        assert_eq!(replay(&id, &[0xff]), Err(unconfirmed()));
        let empty = pb::CommandResult {
            command_id: id.clone(),
            result: None,
        };
        assert_eq!(replay(&id, &empty.encode_to_vec()), Err(unconfirmed()));
    }

    #[tokio::test]
    async fn e4528_a_timeout_returns_only_the_unconfirmed_message() -> std::io::Result<()> {
        let folder = tempfile::tempdir()?;
        let home = folder.path().to_string_lossy().into_owned();
        let env = [("HOME".into(), home.clone()), ("ZDOTDIR".into(), home)];
        let result = launch(Path::new("/bin/sh"), "sleep 1", folder.path(), &env, Duration::ZERO).await;
        assert_eq!(result, Err(unconfirmed()));
        Ok(())
    }
}
