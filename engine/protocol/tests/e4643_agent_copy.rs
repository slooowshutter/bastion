use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{
    AgentServerCopy, CheckAgentServerCopy, Command, CommandResult, HostSnapshot, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4643_review_refuses_cli_and_keeps_identity_out_of_debug() -> Result<(), prost::DecodeError> {
    let mut snapshot = HostSnapshot::default();
    assert!(!snapshot.supports_checked_server_copy);
    snapshot.supports_checked_server_copy = true;
    assert_eq!(encoding::decode_key(&mut snapshot.encode_to_vec().as_slice())?.0, 34);
    let revision = new_id();
    let target = CheckAgentServerCopy {
        agent: "claude".into(),
        account: "test-account".into(),
        organization_id: new_id(),
        name: "fixture-observer".into(),
        url_host: "fixture.example".into(),
        expected_revision: revision.clone(),
        organization_created_ms: 1,
        status: "connected".into(),
    };
    let action = Body::CheckAgentServerCopy(target.clone());
    let rule = action.rule();
    assert_eq!((rule.protocol, rule.name), (2, "check_agent_server_copy"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored && !rule.needs_approver);
    let command = Command {
        command_id: String::new(),
        body: Some(action),
    };
    let copy = AgentServerCopy {
        target: Some(target.clone()),
        revision: revision.clone(),
        hub_name: target.name.clone(),
        server_id: new_id(),
    };
    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::AgentServerCopy(copy)),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 402);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 249);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    let log = format!("{command:?} {result:?}");
    for value in [revision, target.name, target.account, target.url_host, target.organization_id] {
        assert!(!log.contains(&value));
    }
    Ok(())
}
