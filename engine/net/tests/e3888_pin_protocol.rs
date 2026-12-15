use bastion_net::version::{HostNumbers, check_command, rewrite_host_event, rewrite_result};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome, host_event::Event};

#[test]
fn e3888_protocol_one_never_sees_pins_in_snapshots_replies_or_events() {
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::SetWorkspacePin(pb::SetWorkspacePin::default())),
    };
    assert_eq!(
        check_command(1, &command).expect_err("protocol 1").code,
        pb::ErrorCode::InvalidArgument
    );
    assert!(check_command(2, &command).is_ok());
    for (version, supported) in [(1, false), (2, true)] {
        let workspace = pb::Workspace {
            workspace_id: new_id(),
            pin: Some(pb::WorkspacePin {
                pinned: false,
                changed_ms: 10,
            }),
            ..Default::default()
        };
        let mut expected = workspace.clone();
        if !supported {
            expected.pin = None;
        }
        let mut snapshot = pb::HostSnapshot {
            supports_workspace_pins: true,
            workspaces: vec![workspace.clone()],
            ..Default::default()
        };
        HostNumbers::start(version, 1, &mut snapshot);
        assert_eq!(snapshot.supports_workspace_pins, supported);
        assert_eq!(snapshot.workspaces, std::slice::from_ref(&expected));
        let mut event = Event::WorkspaceUpserted(workspace.clone());
        rewrite_host_event(version, &mut event);
        assert_eq!(event, Event::WorkspaceUpserted(expected.clone()));
        let mut reply = pb::CommandResult {
            result: Some(Outcome::Workspace(workspace)),
            ..Default::default()
        };
        rewrite_result(version, &mut reply);
        assert_eq!(reply.result, Some(Outcome::Workspace(expected)));
    }
}
