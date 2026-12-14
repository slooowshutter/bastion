use bastion_protocol::pb::{
    AgentEvent, Command, CommandResult, ReadRecentTools, RecentTools, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e3846_recent_tools_are_an_unstored_private_read() -> Result<(), prost::DecodeError> {
    let target = ReadRecentTools {
        workspace_id: "workspace".into(),
        chat_id: "chat".into(),
        chat_created_ms: 10,
        through_seq: 35,
    };
    let body = Body::ReadRecentTools(target.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_recent_tools"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 365);
    assert_eq!(Command::decode(bytes.as_slice())?, command);

    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::RecentTools(RecentTools {
            target: Some(target),
            first_seq: 13,
            events: vec![AgentEvent {
                seq: 34,
                ts_ms: 57,
                ..Default::default()
            }],
        })),
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 227);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
