use bastion_protocol::pb::{Command, CommandResult, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3654_only_mutations_keep_a_receipt_and_neither_command_is_available_to_cli() -> Result<(), prost::DecodeError> {
    for (tag, body, stored) in [
        (354, Body::ListOwnerMemories(Default::default()), false),
        (355, Body::ChangeOwnerMemory(Default::default()), true),
    ] {
        let rule = body.rule();
        assert_eq!(rule.protocol, 2);
        assert!(rule.app_only && !rule.beside && !rule.registry_stored);
        assert_eq!(rule.stored, stored);
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        let (actual, wire) = encoding::decode_key(&mut bytes.as_slice())?;
        assert_eq!((actual, wire), (tag, encoding::WireType::LengthDelimited));
        assert_eq!(Command::decode(bytes.as_slice())?, command);
    }
    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::OwnerMemories(Default::default())),
    };
    let bytes = result.encode_to_vec();
    let (tag, _) = encoding::decode_key(&mut bytes.as_slice())?;
    assert_eq!(tag, 220);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
