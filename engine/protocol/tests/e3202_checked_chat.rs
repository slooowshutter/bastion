use bastion_protocol::commands::Answerer;
use bastion_protocol::pb::{self, checked_chat_action::Action, command::Body};
use prost::Message;

#[test]
fn e3202_checked_actions_never_decode_as_unconditional_commands() -> Result<(), prost::DecodeError> {
    let chat = pb::Chat {
        chat_id: "chat".into(),
        workspace_id: "workspace".into(),
        last_seq: 42,
        ..Default::default()
    };
    for action in [
        Action::Interrupt(pb::InterruptChat {
            chat_id: chat.chat_id.clone(),
            cancel_queued: false,
        }),
        Action::Retry(pb::RetryChat {
            chat_id: chat.chat_id.clone(),
        }),
    ] {
        let body = Body::CheckedChatAction(pb::CheckedChatAction {
            expected: Some(chat.clone()),
            action: Some(action),
        });
        let rule = body.rule();
        assert_eq!(rule.name, "checked_chat_action");
        assert_eq!(rule.protocol, 2);
        assert!(rule.app_only && !rule.stored && !rule.registry_stored);
        assert_eq!(rule.answerer, Answerer::Engine);
        let command = pb::Command {
            command_id: "checked".into(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(pb::Command::decode(bytes.as_slice())?, command);
    }
    Ok(())
}
