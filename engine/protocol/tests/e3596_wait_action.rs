use bastion_protocol::pb::{self, checked_chat_action::Action, command::Body};
use prost::Message;

// The first protocol 2 implementation understood only stop and retry.
#[derive(Clone, PartialEq, Message)]
struct PreviousAction {
    #[prost(message, optional, tag = "1")]
    expected: Option<pb::Chat>,
    #[prost(oneof = "PreviousChoice", tags = "2, 3")]
    action: Option<PreviousChoice>,
}

#[derive(Clone, PartialEq, prost::Oneof)]
enum PreviousChoice {
    #[prost(message, tag = "2")]
    Interrupt(pb::InterruptChat),
    #[prost(message, tag = "3")]
    Retry(pb::RetryChat),
}

#[test]
fn e3596_false_is_an_explicit_action_and_an_older_host_sees_no_action() -> Result<(), prost::DecodeError> {
    let chat = pb::Chat {
        chat_id: bastion_protocol::ids::new_id(),
        workspace_id: bastion_protocol::ids::new_id(),
        state: pb::SessionState::LimitWait as i32,
        last_seq: 1,
        ..Default::default()
    };
    for on in [false, true] {
        let request = pb::CheckedChatAction {
            expected: Some(chat.clone()),
            action: Some(Action::ContinueAtReset(on)),
        };
        let bytes = request.encode_to_vec();
        assert!(bytes.ends_with(&[4 << 3, u8::from(on)]));
        assert_eq!(pb::CheckedChatAction::decode(bytes.as_slice())?, request);
        let older = PreviousAction::decode(bytes.as_slice())?;
        assert_eq!(older.expected, Some(chat.clone()));
        assert_eq!(older.action, None);
        let rule = Body::CheckedChatAction(request).rule();
        assert_eq!(rule.protocol, 2);
        assert!(rule.app_only && !rule.stored && !rule.registry_stored);
    }
    Ok(())
}
