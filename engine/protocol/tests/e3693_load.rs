use bastion_protocol::pb::{Command, CommandResult, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3693_load_is_a_side_read_for_apps_only() -> Result<(), prost::DecodeError> {
    let body = Body::ReadMachineLoad(Default::default());
    let rule = body.rule();
    assert_eq!(rule.protocol, 2);
    assert_eq!(rule.name, "read_machine_load");
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 356);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::MachineLoad(Default::default())),
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 221);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
