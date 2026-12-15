use bastion_protocol::pb::{
    BranchCommit, BranchCommits, Command, CommandResult, ReadBranchCommits, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e3823_history_is_an_explicit_unstored_app_read() -> Result<(), prost::DecodeError> {
    let request = ReadBranchCommits {
        workspace_id: "workspace".into(),
        project_id: "project".into(),
        workspace_created_ms: 10,
        branch: "topic".into(),
        base_branch: "main".into(),
    };
    let body = Body::ReadBranchCommits(request.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_branch_commits"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 363);
    assert_eq!(Command::decode(bytes.as_slice())?, command);

    let report = BranchCommits {
        target: Some(request),
        head: "a".repeat(40),
        base: "b".repeat(40),
        remote_base: true,
        commits: vec![BranchCommit {
            sha: "a".repeat(40),
            committed_ms: 1_000,
            subject: "Show the selected chat".into(),
            files: 1,
            lines_added: 2,
            lines_removed: 3,
            subject_cut: true,
        }],
        cut: true,
    };
    let result = CommandResult {
        command_id: String::new(),
        result: Some(Outcome::BranchCommits(report)),
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 225);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
