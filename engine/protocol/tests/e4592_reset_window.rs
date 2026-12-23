use bastion_protocol::pb::{
    Chat, Command, CommandResult, ReadResetWindow, ResetWindow, SetResetWindow, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4592_only_the_checked_write_is_stored() -> Result<(), prost::DecodeError> {
    let target = ReadResetWindow {
        organization_id: "team".into(),
        organization_name: "Studio".into(),
        created_ms: 1,
        expected_continue_at_reset: "on".into(),
    };
    let change = SetResetWindow {
        target: Some(target.clone()),
        expected_revision: "previous".into(),
        window: "5h".into(),
    };
    for (body, name, tag, stored) in [
        (Body::ReadResetWindow(target.clone()), "read_reset_window", 398, false),
        (Body::SetResetWindow(change), "set_reset_window", 399, true),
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
        result: Some(Outcome::ResetWindow(ResetWindow {
            target: Some(target),
            window: "5h".into(),
            revision: "new".into(),
        })),
    };
    let bytes = reply.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 247);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, reply);
    Ok(())
}

#[test]
fn e4592_hold_reason_is_an_optional_chat_field() -> Result<(), prost::DecodeError> {
    let mut chat = Chat::default();
    assert_eq!(chat.reset_too_far, None);
    chat.reset_too_far = Some(true);
    let bytes = chat.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 25);
    assert_eq!(Chat::decode(bytes.as_slice())?, chat);
    Ok(())
}
