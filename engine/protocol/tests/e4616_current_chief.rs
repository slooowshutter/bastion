use bastion_protocol::pb::{
    AnswerChiefItem, AnswerCurrentChiefItem, ChiefItem, ClientMessage, Command, HostSnapshot, client_message, command::Body,
};
use prost::{Message, encoding};

#[test]
fn e4616_only_an_advertised_app_can_send_an_ephemeral_checked_answer() -> Result<(), prost::DecodeError> {
    let mut host = HostSnapshot::default();
    assert!(!host.supports_checked_chief_answers);
    host.supports_checked_chief_answers = true;
    assert_eq!(encoding::decode_key(&mut host.encode_to_vec().as_slice())?.0, 33);
    let body = Body::AnswerCurrentChiefItem(AnswerCurrentChiefItem {
        answer: Some(AnswerChiefItem {
            note: "private response".into(),
            ..Default::default()
        }),
        expected_item: Some(ChiefItem {
            body: "private question".into(),
            ..Default::default()
        }),
    });
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "answer_current_chief_item"));
    assert!(rule.app_only && !rule.needs_approver && !rule.stored && !rule.registry_stored && !rule.beside);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 400);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let packet = ClientMessage {
        body: Some(client_message::Body::Command(command)),
    };
    assert!(!format!("{packet:?}").contains("private"));
    Ok(())
}
