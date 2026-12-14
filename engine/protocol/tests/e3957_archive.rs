use bastion_protocol::pb::{ArchivedArtifacts, Command, CommandResult, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3957_archived_pages_are_private_to_one_app_request() -> Result<(), prost::DecodeError> {
    for (number, name, beside, body) in [
        (
            373,
            "list_archived_artifacts",
            true,
            Body::ListArchivedArtifacts(Default::default()),
        ),
        (374, "read_archived_artifact", true, Body::ReadArchivedArtifact(Default::default())),
        (375, "save_archived_artifact", false, Body::SaveArchivedArtifact(Default::default())),
    ] {
        let rule = body.rule();
        assert_eq!((rule.protocol, rule.name, rule.beside), (2, name, beside));
        assert!(rule.app_only && !rule.stored && !rule.registry_stored);
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, number);
        assert_eq!(Command::decode(bytes.as_slice())?, command);
    }
    let list = CommandResult {
        result: Some(Outcome::ArchivedArtifacts(ArchivedArtifacts::default())),
        ..Default::default()
    };
    let bytes = list.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 230);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, list);
    Ok(())
}
