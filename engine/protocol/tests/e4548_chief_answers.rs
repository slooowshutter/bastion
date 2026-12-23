use bastion_protocol::pb::{
    ChiefAnswers, ChiefReceipt, ChiefReceiptOutcome, Command, CommandResult, ReadChiefAnswers, command::Body,
    command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4548_chief_answers_are_ephemeral_private_reads() -> Result<(), prost::DecodeError> {
    let target = ReadChiefAnswers { from_ms: 100, to_ms: 500 };
    let body = Body::ReadChiefAnswers(target);
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_chief_answers"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let wire = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut wire.as_slice())?.0, 397);
    assert_eq!(Command::decode(wire.as_slice())?, command);

    let receipt = ChiefReceipt {
        item_id: bastion_protocol::ids::new_id(),
        answered_ms: 499,
        outcome: ChiefReceiptOutcome::QuestionAnswered as i32,
    };
    let reply = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::ChiefAnswers(ChiefAnswers {
            target: Some(target),
            receipts: vec![receipt],
            cut: true,
        })),
    };
    let wire = reply.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut wire.as_slice())?.0, 246);
    assert_eq!(CommandResult::decode(wire.as_slice())?, reply);
    Ok(())
}
