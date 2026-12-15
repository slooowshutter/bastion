use bastion_protocol::pb::{Command, CommandResult, MachineFacts, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3707_machine_details_are_only_for_the_app_and_are_never_stored() -> Result<(), prost::DecodeError> {
    let body = Body::ReadMachineFacts(Default::default());
    let rule = body.rule();
    assert_eq!(rule.protocol, 2);
    assert_eq!(rule.name, "read_machine_facts");
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 357);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let facts = MachineFacts {
        on_battery: Some(false),
        battery_percent: Some(0),
        ..Default::default()
    };
    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::MachineFacts(facts)),
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 222);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
