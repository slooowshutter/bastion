use bastion_protocol::pb::{ChatPreview, Command, CommandResult, ReadChatPreview, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3867_chat_preview_is_a_private_app_read() -> Result<(), prost::DecodeError> {
    let target = ReadChatPreview {
        workspace_id: "workspace".into(),
        chat_id: "chat".into(),
        chat_created_ms: 10,
        through_seq: 35,
    };
    let body = Body::ReadChatPreview(target.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_chat_preview"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let request = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut request.as_slice())?.0, 366);
    assert_eq!(Command::decode(request.as_slice())?, command);

    for (reply_seq, line) in [(0, ""), (34, "Review complete")] {
        let reply = CommandResult {
            command_id: String::new(),
            result: Some(Outcome::ChatPreview(ChatPreview {
                target: Some(target.clone()),
                reply_seq,
                line: line.into(),
            })),
        };
        let response = reply.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut response.as_slice())?.0, 228);
        assert_eq!(CommandResult::decode(response.as_slice())?, reply);
    }
    Ok(())
}
