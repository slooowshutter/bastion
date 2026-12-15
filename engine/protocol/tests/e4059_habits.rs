use bastion_protocol::pb::{Command, CommandResult, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e4059_only_the_habit_change_is_stored() -> Result<(), prost::DecodeError> {
    for (body, tag, stored) in [
        (Body::ListHabits(Default::default()), 383, false),
        (Body::ChangeHabit(Default::default()), 384, true),
    ] {
        let rule = body.rule();
        assert_eq!(rule.protocol, 2);
        assert_eq!(rule.stored, stored);
        assert!(rule.app_only && !rule.beside && !rule.registry_stored);
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(
            encoding::decode_key(&mut bytes.as_slice())?,
            (tag, encoding::WireType::LengthDelimited)
        );
        assert_eq!(Command::decode(bytes.as_slice())?, command);
    }
    let response = CommandResult {
        result: Some(Outcome::HabitBook(Default::default())),
        ..Default::default()
    };
    let bytes = response.encode_to_vec();
    assert_eq!(
        encoding::decode_key(&mut bytes.as_slice())?,
        (237, encoding::WireType::LengthDelimited)
    );
    assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    Ok(())
}
