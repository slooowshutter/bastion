use bastion_protocol::pb::{
    Command, CommandResult, ProjectMerge, ProjectMerges, ReadProjectMerges, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4447_project_merges_are_private_ephemeral_app_reads() -> Result<(), prost::DecodeError> {
    let target = ReadProjectMerges {
        project_id: "project".into(),
        project_created_ms: 100,
        organization_id: "org".into(),
        organization_created_ms: 90,
        git_login_id: "login".into(),
        repo: "owner/project".into(),
        from_ms: 1_767_225_600_000,
    };
    let body = Body::ReadProjectMerges(target.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_project_merges"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let request = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut request.as_slice())?.0, 389);
    assert_eq!(Command::decode(request.as_slice())?, command);
    for cut in [false, true] {
        let reply = CommandResult {
            command_id: String::new(),
            result: Some(Outcome::ProjectMerges(ProjectMerges {
                target: Some(target.clone()),
                merges: vec![ProjectMerge {
                    number: 12,
                    merged_at: "2026-01-01T12:00:00Z".into(),
                }],
                cut,
            })),
        };
        let wire = reply.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut wire.as_slice())?.0, 243);
        assert_eq!(CommandResult::decode(wire.as_slice())?, reply);
    }
    Ok(())
}
