use bastion_protocol::pb::{AnswerCurrentTest, ClientMessage, Command, TestAnswer, TestItem, client_message, command::Body};
use prost::{Message, encoding};

#[test]
fn e4533_reopen_is_a_separate_unstored_command_and_keeps_the_previous_note_private() -> Result<(), prost::DecodeError> {
    let note = "private review fixture";
    let request = AnswerCurrentTest {
        expected_item: Some(TestItem {
            answer: TestAnswer::DoesNotWork.into(),
            note: note.into(),
            ..Default::default()
        }),
        ..Default::default()
    };
    let body = Body::ReopenCurrentTest(request);
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "reopen_current_test"));
    assert!(rule.app_only && !rule.needs_approver && !rule.stored && !rule.registry_stored && !rule.beside);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 396);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let packet = ClientMessage {
        body: Some(client_message::Body::Command(command)),
    };
    assert!(!format!("{packet:?}").contains(note));
    Ok(())
}
