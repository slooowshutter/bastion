use bastion_protocol::pb::{CheckWorkspaceCommand, ClientMessage, Command, RunWorkspaceCommand, client_message, command::Body};
use prost::{Message, encoding};

#[test]
fn e4528_only_an_approver_can_check_the_reviewed_revision_without_logging_the_command() -> Result<(), prost::DecodeError> {
    let line = "echo local-check-fixture";
    let check = CheckWorkspaceCommand {
        run: Some(RunWorkspaceCommand {
            command: line.into(),
            ..Default::default()
        }),
        head: "reviewed-head".into(),
        base: "reviewed-base".into(),
    };
    let body = Body::CheckWorkspaceCommand(check);
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "check_workspace_command"));
    assert!(rule.app_only && rule.needs_approver && rule.stored && rule.beside && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 395);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let packet = ClientMessage {
        body: Some(client_message::Body::Command(command)),
    };
    assert!(!format!("{packet:?}").contains(line));
    Ok(())
}
