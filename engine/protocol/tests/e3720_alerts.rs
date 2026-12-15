use bastion_protocol::pb::{Command, CommandResult, PhoneAlerts, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3720_alerts_belong_to_app_callers_and_only_changes_are_stored() -> Result<(), prost::DecodeError> {
    for (body, name, tag, stored) in [
        (Body::ReadPhoneAlerts(Default::default()), "read_phone_alerts", 358, false),
        (Body::ChangePhoneAlerts(Default::default()), "change_phone_alerts", 359, true),
    ] {
        let rule = body.rule();
        assert_eq!(rule.protocol, 2);
        assert!(rule.app_only && !rule.beside && !rule.registry_stored);
        assert_eq!(rule.stored, stored);
        assert_eq!(rule.name, name);
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, tag);
        assert_eq!(Command::decode(bytes.as_slice())?, command);
    }
    let alerts = PhoneAlerts {
        mute_finished: true,
        ..Default::default()
    };
    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::PhoneAlerts(alerts)),
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 223);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
