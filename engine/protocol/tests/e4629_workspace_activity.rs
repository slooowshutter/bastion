use bastion_protocol::pb::{
    Command, CommandResult, ReadBranchCommits, ReadWorkspaceActivity, WorkspaceActivity, WorkspaceActivityEntry, WorkspaceActivityKind,
    WorkspaceStage, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4629_activity_is_an_ephemeral_app_only_read() -> Result<(), prost::DecodeError> {
    let target = ReadWorkspaceActivity {
        target: Some(ReadBranchCommits {
            workspace_id: bastion_protocol::ids::new_id(),
            ..Default::default()
        }),
        project_created_ms: 1,
        organization_id: bastion_protocol::ids::new_id(),
        ..Default::default()
    };
    let body = Body::ReadWorkspaceActivity(target.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_workspace_activity"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored && !rule.needs_approver);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 401);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let event = WorkspaceActivityEntry {
        event_id: bastion_protocol::ids::new_id(),
        at_ms: 2,
        kind: WorkspaceActivityKind::StageChanged.into(),
        previous: WorkspaceStage::Idea.into(),
        current: WorkspaceStage::Building.into(),
        ..Default::default()
    };
    let reply = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::WorkspaceActivity(WorkspaceActivity {
            target: Some(target),
            entries: vec![event],
            cut: true,
        })),
    };
    let bytes = reply.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 248);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, reply);
    Ok(())
}
