use bastion_protocol::pb::{Command, ReadBranchCommits, RunWorkspaceCommand, command::Body};
use prost::{Message, encoding};

#[test]
fn e4474_run_is_ordered_deduplicated_and_private_to_an_app_approver() -> Result<(), prost::DecodeError> {
    let body = Body::RunWorkspaceCommand(RunWorkspaceCommand {
        target: Some(ReadBranchCommits {
            workspace_id: "workspace".into(),
            project_id: "project".into(),
            workspace_created_ms: 300,
            branch: "feature".into(),
            base_branch: "main".into(),
        }),
        project_created_ms: 200,
        organization_id: "organization".into(),
        organization_created_ms: 100,
        origin_sha256: vec![5; 32],
        port: 9090,
        command: "echo local-development-check".into(),
        git_login_id: "login".into(),
    });
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "run_workspace_command"));
    assert!(rule.app_only && rule.needs_approver && rule.stored);
    assert!(!rule.beside && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    assert!(!format!("{command:?}").contains("local-development-check"));
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 390);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    Ok(())
}
