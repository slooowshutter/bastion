use bastion_net::version::{HostNumbers, check_command};
use bastion_protocol::pb::{Command, DeleteIdea, HostSnapshot, command::Body};

#[test]
fn e3924_only_v2_can_advertise_and_request_deletion() {
    assert!(!HostSnapshot::default().supports_idea_deletion);
    let command = Command {
        command_id: bastion_protocol::ids::new_id(),
        body: Some(Body::DeleteIdea(DeleteIdea::default())),
    };
    for version in [1, 2] {
        let mut snapshot = HostSnapshot {
            supports_idea_deletion: true,
            ..Default::default()
        };
        HostNumbers::start(version, 1, &mut snapshot);
        assert_eq!(snapshot.supports_idea_deletion, version == 2);
        assert_eq!(check_command(version, &command).is_ok(), version == 2);
    }
}
