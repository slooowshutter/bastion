use bastion_protocol::pb::{Command, ReadWorkspaceArtifact, command::Body};
use prost::{Message, encoding};

#[test]
fn e3937_a_workspace_page_is_read_only_for_this_app_request() -> Result<(), prost::DecodeError> {
    let body = Body::ReadWorkspaceArtifact(ReadWorkspaceArtifact {
        workspace_id: "workspace".into(),
        workspace_created_ms: 10,
        path: ".context/artifacts/summary.html".into(),
    });
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_workspace_artifact"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 369);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    Ok(())
}
