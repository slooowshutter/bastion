use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome, mcp_header_keys::Action};
use prost::Message;

fn redacted(value: &impl std::fmt::Debug, row: &pb::McpHeaderKey) {
    for text in [format!("{value:?}"), format!("{value:#?}")] {
        assert!(text.contains("McpHeaderKey(<redacted>)"));
        assert!(!text.contains(&row.key_id) && !text.contains(&row.name));
    }
}

#[test]
fn e4268_the_same_row_is_private_in_a_rename_and_a_reply() -> Result<(), prost::DecodeError> {
    let row = pb::McpHeaderKey {
        key_id: new_id(),
        name: new_id(),
    };
    let action = Action::Rename(row.clone());
    redacted(&row, &row);
    redacted(&action, &row);
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::McpHeaderKeys(pb::McpHeaderKeys {
            action: Some(action),
            ..Default::default()
        })),
    };
    redacted(&command, &row);
    let list = pb::McpHeaderList {
        keys: vec![row.clone()],
        ..Default::default()
    };
    redacted(&list, &row);
    let reply = pb::CommandResult {
        command_id: command.command_id.clone(),
        result: Some(Outcome::McpHeaderList(list)),
    };
    redacted(&reply, &row);
    assert!(pb::Command::decode(command.encode_to_vec().as_slice())? == command);
    assert!(pb::CommandResult::decode(reply.encode_to_vec().as_slice())? == reply);
    Ok(())
}
