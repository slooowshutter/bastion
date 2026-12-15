use bastion_protocol::pb::{Command, command::Body};
use prost::{Message, encoding};

#[test]
fn e3570_priority_is_a_distinct_stored_app_command() -> Result<(), prost::DecodeError> {
    let body = Body::PreferClaudeAccount(Default::default());
    let rule = body.rule();
    assert_eq!(rule.protocol, 2);
    assert!(rule.stored && rule.app_only && !rule.beside && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    let (tag, wire) = encoding::decode_key(&mut bytes.as_slice())?;
    assert_eq!(tag, 352);
    assert_eq!(wire, encoding::WireType::LengthDelimited);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    Ok(())
}
