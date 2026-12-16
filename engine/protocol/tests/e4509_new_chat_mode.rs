use bastion_protocol::pb::{
    ClaudeNewChatMode, Command, CommandResult, ReadClaudeNewChatMode, SetClaudeNewChatMode, command::Body,
    command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4509_ordered_app_commands_store_only_the_write() -> Result<(), prost::DecodeError> {
    let target = ReadClaudeNewChatMode {
        organization_id: "organization".into(),
        organization_name: "Studio".into(),
        created_ms: 1,
        expected_accounts: vec![],
    };
    let change = SetClaudeNewChatMode {
        target: Some(target.clone()),
        expected_revision: "earlier".into(),
        mode: "most-room".into(),
    };
    for (body, name, tag, stored) in [
        (Body::ReadClaudeNewChatMode(target.clone()), "read_claude_new_chat_mode", 393, false),
        (Body::SetClaudeNewChatMode(change), "set_claude_new_chat_mode", 394, true),
    ] {
        let rule = body.rule();
        assert_eq!((rule.protocol, rule.name, rule.stored), (2, name, stored));
        assert!(rule.app_only && !rule.needs_approver && !rule.beside && !rule.registry_stored);
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, tag);
        assert_eq!(Command::decode(bytes.as_slice())?, command);
    }
    let reply = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::ClaudeNewChatMode(ClaudeNewChatMode {
            target: Some(target),
            mode: "most-room".into(),
            revision: "later".into(),
        })),
    };
    let bytes = reply.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 245);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, reply);
    Ok(())
}
