use bastion_protocol::pb::{Command, CommandResult, ReviewAlerts, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3739_alerts_belong_to_app_callers_and_only_changes_are_stored() -> Result<(), prost::DecodeError> {
    for (body, name, tag, stored) in [
        (Body::ReadReviewAlerts(Default::default()), "read_review_alerts", 361, false),
        (Body::ChangeReviewAlerts(Default::default()), "change_review_alerts", 362, true),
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
    let alerts = ReviewAlerts {
        ready_to_merge: true,
        ..Default::default()
    };
    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::ReviewAlerts(alerts)),
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 224);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
