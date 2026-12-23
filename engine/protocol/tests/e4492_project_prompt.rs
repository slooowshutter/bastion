use bastion_protocol::pb::{
    ClientMessage, Command, CommandResult, HostMessage, ProjectPrompt, ReadProjectPrompt, SetProjectPrompt, client_message, command::Body,
    command_result::Result as Outcome, host_message,
};
use prost::{Message, encoding};

#[test]
fn e4492_only_a_write_stores_the_result_and_neither_packet_prints_the_instruction() -> Result<(), prost::DecodeError> {
    let target = ReadProjectPrompt {
        project_id: "project".into(),
        project_created_ms: 3,
        organization_id: "organization".into(),
        organization_created_ms: 2,
        origin_sha256: vec![9; 32],
    };
    let text = "Use the documented local fixtures.";
    let set = SetProjectPrompt {
        target: Some(target.clone()),
        expected_revision: String::new(),
        text: text.into(),
    };
    for (body, name, tag, stored) in [
        (Body::ReadProjectPrompt(target.clone()), "read_project_prompt", 391, false),
        (Body::SetProjectPrompt(set), "set_project_prompt", 392, true),
    ] {
        let rule = body.rule();
        assert_eq!((rule.protocol, rule.name, rule.stored), (2, name, stored));
        assert!(rule.app_only && rule.needs_approver && !rule.beside && !rule.registry_stored);
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, tag);
        assert_eq!(Command::decode(bytes.as_slice())?, command);
        let packet = ClientMessage {
            body: Some(client_message::Body::Command(command)),
        };
        assert!(!format!("{packet:?}").contains(text));
    }

    let reply = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::ProjectPrompt(ProjectPrompt {
            target: Some(target),
            revision: "revision".into(),
            text: text.into(),
        })),
    };
    let bytes = reply.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 244);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, reply);
    let packet = HostMessage {
        body: Some(host_message::Body::CommandResult(reply)),
    };
    assert!(!format!("{packet:?}").contains(text));
    Ok(())
}
