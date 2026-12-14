use bastion_protocol::pb::{
    Command, CommandResult, McpHeaderKeys, McpHeaderList, McpHeaderOrder, command::Body, command_result::Result as Outcome,
    mcp_header_keys::Action,
};
use prost::{Message, encoding};

#[test]
fn e4108_only_the_app_approver_can_request_a_transient_header_list() -> Result<(), prost::DecodeError> {
    let body = Body::McpHeaderKeys(McpHeaderKeys {
        action: Some(Action::Order(McpHeaderOrder {
            key_ids: vec!["backup".into(), "primary".into()],
        })),
        ..Default::default()
    });
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "mcp_header_keys"));
    assert!(rule.app_only && rule.needs_approver && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        body: Some(body),
        ..Default::default()
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 387);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let response = CommandResult {
        result: Some(Outcome::McpHeaderList(McpHeaderList::default())),
        ..Default::default()
    };
    let bytes = response.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 240);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    Ok(())
}
