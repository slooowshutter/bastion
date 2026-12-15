use bastion_protocol::pb::{Command, CommandResult, HabitActivity, ReadHabitActivity, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e4095_private_activity_preserves_zeros_and_bucket_order() -> Result<(), prost::DecodeError> {
    let body = Body::ReadHabitActivity(ReadHabitActivity::default());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_habit_activity"));
    assert!(rule.app_only && !rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        body: Some(body),
        ..Default::default()
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 386);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let response = CommandResult {
        result: Some(Outcome::HabitActivity(HabitActivity {
            revision: String::new(),
            checked_ms: 100,
            calls: vec![1, 0, u64::MAX, 0],
        })),
        ..Default::default()
    };
    let bytes = response.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 239);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    Ok(())
}
