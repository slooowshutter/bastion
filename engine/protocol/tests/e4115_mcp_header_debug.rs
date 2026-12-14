use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome, mcp_header_keys::Action};

fn redacted(message: &impl std::fmt::Debug, markers: &[String]) {
    for printed in [format!("{message:?}"), format!("{message:#?}")] {
        assert!(printed.contains("<redacted>"));
        assert!(!markers.iter().any(|marker| printed.contains(marker)));
    }
}

#[test]
fn e4115_add_replace_and_read_hide_the_entire_target_and_unvalidated_input() {
    let markers = [new_id(), new_id(), new_id(), new_id(), new_id(), new_id(), new_id()];
    let target = pb::McpHeaderTarget {
        server_id: markers[0].clone(),
        url: format!("https://example.test/{}?q={}", markers[1], markers[2]),
        header_name: markers[3].clone(),
        created_ms: 1,
    };
    let add = pb::McpHeaderValue {
        name: markers[4].clone(),
        value: markers[5].clone(),
        ..Default::default()
    };
    let replace = pb::McpHeaderValue {
        key_id: markers[6].clone(),
        value: markers[5].clone(),
        ..Default::default()
    };
    redacted(&target, &markers);
    redacted(&add, &markers);
    redacted(&replace, &markers);
    for action in [Action::Add(add), Action::Replace(replace), Action::Read(pb::Done {})] {
        let request = pb::McpHeaderKeys {
            target: Some(target.clone()),
            expected_revision: if matches!(action, Action::Read(_)) {
                String::new()
            } else {
                new_id()
            },
            action: Some(action),
        };
        redacted(&request, &markers);
        let command = pb::Command {
            command_id: new_id(),
            body: Some(Body::McpHeaderKeys(request)),
        };
        redacted(&command, &markers);
    }
    let list = pb::McpHeaderList {
        target: Some(target),
        revision: new_id(),
        keys: Vec::new(),
    };
    redacted(&list, &markers);
    let result = pb::CommandResult {
        command_id: new_id(),
        result: Some(Outcome::McpHeaderList(list)),
    };
    redacted(&result, &markers);
}
