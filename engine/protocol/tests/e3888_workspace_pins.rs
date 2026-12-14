use bastion_protocol::pb::{Command, HostSnapshot, SetWorkspacePin, Workspace, WorkspacePin, command::Body};
use prost::{Message, encoding};

#[test]
fn e3888_workspace_pin_is_an_app_change() -> Result<(), prost::DecodeError> {
    let body = Body::SetWorkspacePin(SetWorkspacePin {
        workspace_id: "workspace".into(),
        created_ms: 10,
        expected_changed_ms: 22,
        pinned: false,
    });
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "set_workspace_pin"));
    assert!(rule.app_only && rule.stored && !rule.beside && !rule.registry_stored && !rule.needs_approver);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let request = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut request.as_slice())?.0, 367);
    assert_eq!(Command::decode(request.as_slice())?, command);
    Ok(())
}

#[test]
fn e3888_snapshot_distinguishes_a_missing_pin_and_an_unpin() -> Result<(), prost::DecodeError> {
    let snapshot = HostSnapshot {
        supports_workspace_pins: true,
        workspaces: vec![
            Workspace::default(),
            Workspace {
                pin: Some(WorkspacePin {
                    pinned: false,
                    changed_ms: 23,
                }),
                ..Workspace::default()
            },
        ],
        ..HostSnapshot::default()
    };
    let bytes = snapshot.encode_to_vec();
    assert_eq!(HostSnapshot::decode(bytes.as_slice())?, snapshot);
    assert_eq!(HostSnapshot::decode(&[][..])?, HostSnapshot::default());
    Ok(())
}
