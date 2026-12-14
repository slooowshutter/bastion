use bastion_protocol::pb::{
    Command, CommandResult, ReadTurnPreview, TurnPreview, TurnStatus, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e3827_turn_preview_is_a_private_unstored_read() -> Result<(), prost::DecodeError> {
    let target = ReadTurnPreview {
        workspace_id: "workspace".into(),
        chat_id: "chat".into(),
        chat_created_ms: 10,
        turn_id: "turn".into(),
        usage_ms: 15,
        outcome: TurnStatus::Failed as i32,
    };
    let body = Body::ReadTurnPreview(target.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_turn_preview"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 364);
    assert_eq!(Command::decode(bytes.as_slice())?, command);

    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::TurnPreview(TurnPreview {
            target: Some(target),
            prompt: "Read a file".into(),
            prompt_cut: true,
            response: "File unavailable".into(),
            response_cut: false,
            failure: "Agent exited".into(),
            failure_cut: true,
        })),
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 226);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
