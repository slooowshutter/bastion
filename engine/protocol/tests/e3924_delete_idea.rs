use bastion_protocol::pb::{Command, DeleteIdea, command::Body};
use prost::{Message, encoding};

#[test]
fn e3924_only_apps_can_delete_a_revision() -> Result<(), prost::DecodeError> {
    let body = Body::DeleteIdea(DeleteIdea {
        idea_id: bastion_protocol::ids::new_id(),
        created_ms: 10,
        edited_ms: 14,
    });
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "delete_idea"));
    assert!(rule.app_only && !rule.beside && !rule.stored && !rule.registry_stored && !rule.needs_approver);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let request = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut request.as_slice())?.0, 368);
    assert_eq!(Command::decode(request.as_slice())?, command);
    Ok(())
}
