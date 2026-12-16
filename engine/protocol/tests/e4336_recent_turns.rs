use bastion_protocol::pb::{
    ChatTurnOutcome, Command, CommandResult, ReadRecentTurns, RecentTurns, RecordedTurn, TurnStatus, command::Body,
    command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4336_recorded_intervals_are_private_app_reads_and_preserve_zero() -> Result<(), prost::DecodeError> {
    let target = ReadRecentTurns {
        workspace_id: "workspace".into(),
        chat_id: "chat".into(),
        chat_created_ms: 10,
        through_seq: 25,
    };
    let body = Body::ReadRecentTurns(target.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_recent_turns"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let request = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut request.as_slice())?.0, 388);
    assert_eq!(Command::decode(request.as_slice())?, command);

    for duration_ms in [None, Some(0), Some(20)] {
        let turn = RecordedTurn {
            started_seq: 17,
            started_ms: 100,
            outcome: Some(ChatTurnOutcome {
                status: TurnStatus::Completed.into(),
                seq: 24,
                completed_ms: 175,
                duration_ms,
            }),
        };
        let reply = CommandResult {
            command_id: String::new(),
            result: Some(Outcome::RecentTurns(RecentTurns {
                target: Some(target.clone()),
                first_seq: 12,
                turns: vec![turn],
            })),
        };
        let wire = reply.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut wire.as_slice())?.0, 242);
        assert_eq!(CommandResult::decode(wire.as_slice())?, reply);
    }
    Ok(())
}
