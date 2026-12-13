use bastion_protocol::pb::{Command, command::Body};
use prost::{Message, encoding};

#[test]
fn s3500_followup_commands_are_distinct_from_project_icons_and_rooms() -> Result<(), prost::DecodeError> {
    for (number, body) in [
        (340, Body::ListProjectIcons(Default::default())),
        (341, Body::ReadProjectIconFile(Default::default())),
        (342, Body::SetProjectIcon(Default::default())),
        (350, Body::ChangeVaultPool(Default::default())),
        (351, Body::CheckedChatAction(Default::default())),
    ] {
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        let (tag, wire) = encoding::decode_key(&mut bytes.as_slice())?;
        assert_eq!(tag, number);
        assert_eq!(wire, encoding::WireType::LengthDelimited);
        assert_eq!(Command::decode(bytes.as_slice())?, command);
    }

    // Messages from Rooms must not become Vault writes or unchecked chat actions.
    for number in 320..=329 {
        let mut bytes = Vec::new();
        encoding::encode_key(number, encoding::WireType::LengthDelimited, &mut bytes);
        bytes.push(0);
        let command = Command::decode(bytes.as_slice())?;
        assert!(!matches!(command.body, Some(Body::ChangeVaultPool(_) | Body::CheckedChatAction(_))));
    }
    Ok(())
}
