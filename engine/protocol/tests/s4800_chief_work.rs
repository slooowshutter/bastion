use bastion_protocol::pb::{self, command::Body};
use prost::Message;

#[test]
fn s4800_commands_are_private_app_only_and_cannot_replay_stored_results() {
    let commands = [
        Body::ReadChiefWork(pb::ReadChiefWork::default()),
        Body::ChangeChiefRequest(pb::ChangeChiefRequest::default()),
        Body::ChangeReportedPlan(pb::ChangeReportedPlan::default()),
        Body::StartReportedPlan(pb::StartReportedPlan::default()),
        Body::ResolveWorkerAttempt(pb::ResolveWorkerAttempt::default()),
    ];
    for command in commands {
        let rule = command.rule();
        assert_eq!(rule.protocol, 2);
        assert!(rule.app_only && !rule.stored && !rule.registry_stored);
        assert_eq!(rule.beside, matches!(command, Body::ReadChiefWork(_)));
    }
}

#[test]
fn s4800_legacy_plans_keep_their_policy_and_work_records_redact_debug_text() -> Result<(), prost::DecodeError> {
    let before = pb::Plan::decode(&[][..])?;
    assert!(!before.requires_worker_reports && before.work_revision.is_empty());
    assert!(!pb::HostSnapshot::default().supports_chief_work);
    let note = "Private owner correction";
    let resolve = pb::ResolveWorkerAttempt {
        resolution: note.into(),
        ..Default::default()
    };
    let change = pb::ChangeChiefRequest {
        title: note.into(),
        ..Default::default()
    };
    let report = pb::WorkerReport {
        summary: note.into(),
        ..Default::default()
    };
    assert!(!format!("{resolve:?}{change:?}{report:?}").contains(note));
    Ok(())
}
