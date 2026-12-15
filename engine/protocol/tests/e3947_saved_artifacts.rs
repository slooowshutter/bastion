use bastion_protocol::pb::{Command, CommandResult, SavedArtifacts, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3947_saved_pages_are_private_to_one_app_request() -> Result<(), prost::DecodeError> {
    for (number, name, beside, body) in [
        (370, "list_saved_artifacts", true, Body::ListSavedArtifacts(Default::default())),
        (371, "read_saved_artifact", true, Body::ReadSavedArtifact(Default::default())),
        (372, "change_saved_artifact", false, Body::ChangeSavedArtifact(Default::default())),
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
        result: Some(Outcome::SavedArtifacts(SavedArtifacts::default())),
        ..Default::default()
    };
    let bytes = list.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 229);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, list);
    Ok(())
}
