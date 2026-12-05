//! What the acceptance tests of a move share (CONTRACTS-8.md section 7,
//! cards E806a to E809d): two whole engines on two roots, a source and a
//! target (each an `EngineWorld`, each with its own host ID, home folder and
//! projects folder), the eight commands sent as the Mac app sends them (a
//! token device of the host's `devices.json`, on the local socket: an
//! approver, 3.2), and the part of the app in 7.1: the carry of the bytes,
//! one chunk at a time, and the whole path.
//!
//! The engines never talk to each other: as in the app, every byte goes
//! through the test.

use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{ErrorCode, WorkspaceState};
use bastion_term::registry::{Caller, Upper};

use super::engine_world::{EngineWorld, PATIENCE};

/// The organization that every new store has, with the same ID on every
/// host (CONTRACTS-2.md decision 5).
pub const PERSONAL: &str = bastion_store::FIRST_ORGANIZATION_ID;

/// A source and a target.
pub struct Two {
    pub source: EngineWorld,
    pub target: EngineWorld,
}

impl Two {
    /// Two engines on two new roots, with the real `git` and a `gh` that
    /// prints nothing.
    pub async fn new() -> Two {
        Two::with_gh("exit 0", "exit 0").await
    }

    /// As `new`, with the bodies of the scripts that stand for `gh` on each.
    pub async fn with_gh(source_gh: &str, target_gh: &str) -> Two {
        Two {
            source: EngineWorld::new(source_gh).await,
            target: EngineWorld::new(target_gh).await,
        }
    }
}

/// The `Welcome.host_id` of the engine of `w`.
pub fn host_id(w: &EngineWorld) -> String {
    w.registry.host_id()
}

/// The device of the Mac app on the host of `w`: a token device of its
/// `devices.json`, made once (3.2: an approver that is not `cli`).
pub fn mac(w: &EngineWorld) -> Caller {
    let paths = Paths::new(w.top.join("root"));
    let devices = DeviceStore::open(&paths.devices_file()).expect("the devices file");
    let marker = w.top.join("mac-device-id");
    let device_id = match std::fs::read_to_string(&marker) {
        Ok(id) => id,
        Err(_) => {
            let id = new_id();
            devices.issue(&id, "MacBook").expect("a token device");
            std::fs::write(&marker, &id).expect("write the marker");
            id
        }
    };
    Caller {
        device_id,
        local: true,
        connection: 1,
        peer_pid: None,
    }
}

/// Runs `body` on the engine of `w` as the Mac app, with a new command ID.
pub async fn as_mac(w: &EngineWorld, body: Body) -> Result<Outcome, pb::Error> {
    as_mac_with(w, &new_id(), body).await
}

/// Runs `body` on the engine of `w` as the Mac app, with `command_id`.
pub async fn as_mac_with(w: &EngineWorld, command_id: &str, body: Body) -> Result<Outcome, pb::Error> {
    let command = pb::Command {
        command_id: command_id.to_string(),
        body: Some(body),
    };
    let result = Upper::execute_from(&w.engine, command, &mac(w)).await;
    match result.result.expect("a result") {
        Outcome::Error(error) => Err(error),
        outcome => Ok(outcome),
    }
}

fn unexpected<T>(what: &str, outcome: Outcome) -> Result<T, pb::Error> {
    panic!("{what}: an answer of another kind: {outcome:?}")
}

pub async fn preview(w: &EngineWorld, workspace_id: &str) -> Result<pb::MovePreview, pb::Error> {
    let body = Body::PreviewMove(pb::PreviewMove {
        workspace_id: workspace_id.to_string(),
    });
    match as_mac(w, body).await? {
        Outcome::MovePreview(preview) => Ok(preview),
        other => unexpected("preview_move", other),
    }
}

pub fn prepare_body(workspace_id: &str, target_host_id: &str, include_shared: &[&str], full_bundle: bool) -> Body {
    Body::MoveOutPrepare(pb::MoveOutPrepare {
        workspace_id: workspace_id.to_string(),
        include_shared: include_shared.iter().map(|entry| entry.to_string()).collect(),
        target_host_id: target_host_id.to_string(),
        full_bundle,
    })
}

pub async fn prepare(
    w: &EngineWorld,
    workspace_id: &str,
    target_host_id: &str,
    include_shared: &[&str],
    full_bundle: bool,
) -> Result<pb::MoveManifest, pb::Error> {
    match as_mac(w, prepare_body(workspace_id, target_host_id, include_shared, full_bundle)).await? {
        Outcome::MoveManifest(manifest) => Ok(manifest),
        other => unexpected("move_out_prepare", other),
    }
}

pub async fn read(w: &EngineWorld, move_id: &str, file: &str, offset: u64) -> Result<pb::MoveChunk, pb::Error> {
    let body = Body::MoveRead(pb::MoveRead {
        move_id: move_id.to_string(),
        file: file.to_string(),
        offset,
    });
    match as_mac(w, body).await? {
        Outcome::MoveChunk(chunk) => Ok(chunk),
        other => unexpected("move_read", other),
    }
}

pub async fn out_finish(w: &EngineWorld, move_id: &str) -> Result<pb::Workspace, pb::Error> {
    let body = Body::MoveOutFinish(pb::MoveOutFinish {
        move_id: move_id.to_string(),
    });
    match as_mac(w, body).await? {
        Outcome::Workspace(workspace) => Ok(workspace),
        other => unexpected("move_out_finish", other),
    }
}

pub async fn cancel(w: &EngineWorld, move_id: &str) -> Result<(), pb::Error> {
    let body = Body::MoveCancel(pb::MoveCancel {
        move_id: move_id.to_string(),
    });
    match as_mac(w, body).await? {
        Outcome::Done(_) => Ok(()),
        other => unexpected("move_cancel", other),
    }
}

pub fn begin_body(manifest: &pb::MoveManifest, organization_id: &str, project_id: &str, check_only: bool) -> Body {
    Body::MoveInBegin(pb::MoveInBegin {
        manifest: Some(manifest.clone()),
        organization_id: organization_id.to_string(),
        project_id: project_id.to_string(),
        check_only,
    })
}

pub async fn begin(
    w: &EngineWorld,
    manifest: &pb::MoveManifest,
    organization_id: &str,
    project_id: &str,
    check_only: bool,
) -> Result<pb::MoveInStatus, pb::Error> {
    match as_mac(w, begin_body(manifest, organization_id, project_id, check_only)).await? {
        Outcome::MoveInStatus(status) => Ok(status),
        other => unexpected("move_in_begin", other),
    }
}

pub async fn write(w: &EngineWorld, move_id: &str, file: &str, offset: u64, data: Vec<u8>) -> Result<pb::MoveWritten, pb::Error> {
    let body = Body::MoveWrite(pb::MoveWrite {
        move_id: move_id.to_string(),
        file: file.to_string(),
        offset,
        data,
    });
    match as_mac(w, body).await? {
        Outcome::MoveWritten(written) => Ok(written),
        other => unexpected("move_write", other),
    }
}

pub async fn in_finish(w: &EngineWorld, move_id: &str) -> Result<pb::Workspace, pb::Error> {
    let body = Body::MoveInFinish(pb::MoveInFinish {
        move_id: move_id.to_string(),
    });
    match as_mac(w, body).await? {
        Outcome::Workspace(workspace) => Ok(workspace),
        other => unexpected("move_in_finish", other),
    }
}

/// The head of a preview as the app sends it with `check_only` (7.1).
pub fn head_of(preview: &pb::MovePreview) -> pb::MoveManifest {
    preview.head.clone().expect("a preview has a head")
}

/// The carry of 7.6, as the app does it: one file after the other in the
/// order of the manifest, from what the target holds (`status.files`), a
/// read of the source, then a write to the target, the next read only
/// after the write answered. A write that was not written goes on from
/// what the target says.
pub async fn carry(
    source: &EngineWorld,
    target: &EngineWorld,
    manifest: &pb::MoveManifest,
    status: &pb::MoveInStatus,
) -> Result<(), pb::Error> {
    for file in &manifest.files {
        let mut offset = status
            .files
            .iter()
            .find(|held| held.name == file.name)
            .map_or(0, |held| held.received);
        while offset < file.bytes {
            let chunk = read(source, &manifest.move_id, &file.name, offset).await?;
            assert!(
                !chunk.data.is_empty(),
                "{}: an empty chunk at {offset} of {}",
                file.name,
                file.bytes
            );
            let written = write(target, &manifest.move_id, &file.name, offset, chunk.data).await?;
            offset = written.received;
        }
    }
    Ok(())
}

/// The whole path of 7.1, as the app runs it, for a workspace of the
/// source: preview, the check-only begin on the target (no lack, else the
/// answer is the lacks as an error), prepare, begin, carry, finish on the
/// target, finish on the source. The answer: the workspace on the target
/// (`READY`) and on the source (`MOVED`).
pub async fn move_workspace(
    source: &EngineWorld,
    target: &EngineWorld,
    workspace_id: &str,
) -> Result<(pb::Workspace, pb::Workspace), pb::Error> {
    let seen = preview(source, workspace_id).await?;
    let checked = begin(target, &head_of(&seen), PERSONAL, "", true).await?;
    if !checked.lacks.is_empty() {
        return Err(pb::Error {
            code: ErrorCode::FailedPrecondition as i32,
            message: format!("the target lacks: {:?}", checked.lacks),
        });
    }
    let manifest = prepare(source, workspace_id, &host_id(target), &[], false).await?;
    let opened = begin(target, &manifest, PERSONAL, "", false).await?;
    assert_eq!(opened.move_id, manifest.move_id, "the move opens on the target: {opened:?}");
    carry(source, target, &manifest, &opened).await?;
    let there = in_finish(target, &manifest.move_id).await?;
    let here = out_finish(source, &manifest.move_id).await?;
    Ok((there, here))
}

/// The value of an answer, or a failure of the test that shows the error:
/// a card that is not built yet fails here with `not built yet: card <ID>`
/// in the text.
pub fn ok<T>(what: &str, result: Result<T, pb::Error>) -> T {
    match result {
        Ok(value) => value,
        Err(error) => panic!("{what}: {:?} {}", ErrorCode::try_from(error.code), error.message),
    }
}

/// The error of an answer that must fail, or a failure of the test.
pub fn refused<T: std::fmt::Debug>(what: &str, result: Result<T, pb::Error>) -> pb::Error {
    match result {
        Ok(value) => panic!("{what}: no error but {value:?}"),
        Err(error) if error.message.contains("not built yet: card ") => panic!("{what}: {}", error.message),
        Err(error) => error,
    }
}

/// Asserts the code and the text of an error.
pub fn assert_error(error: &pb::Error, code: ErrorCode, message: &str) {
    assert_eq!(
        (ErrorCode::try_from(error.code), error.message.as_str()),
        (Ok(code), message),
        "the error"
    );
}

/// Waits until the workspace of `w` has `state` (and no error), or fails.
pub async fn settled(w: &EngineWorld, workspace_id: &str, state: WorkspaceState) -> pb::Workspace {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let now = w.store.lock().expect("lock").workspace(workspace_id).expect("read");
        if let Some(workspace) = now.as_ref()
            && workspace.state == state as i32
            && workspace.error.is_none()
        {
            return workspace.clone();
        }
        assert!(Instant::now() < deadline, "the workspace never reached {state:?}: {now:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// The rows of `move` of the store of `w`.
pub fn move_rows(w: &EngineWorld) -> Vec<bastion_store::MoveRow> {
    w.store.lock().expect("lock").moves().expect("read the moves")
}

/// The open intents of `w`: kind, subject, step.
pub fn intents(w: &EngineWorld) -> Vec<(String, String, u32)> {
    let open = w.store.lock().expect("lock").open_intents().expect("read");
    open.into_iter()
        .map(|intent| (intent.kind, intent.subject_id, intent.step))
        .collect()
}

/// `state/moves/<move_id>/` of `w`.
pub fn move_folder(w: &EngineWorld, move_id: &str) -> std::path::PathBuf {
    Paths::new(w.top.join("root")).move_folder(move_id)
}
