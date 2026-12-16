use bastion_protocol::pb::{
    Command, CommandResult, RedisSlowEntry, RedisSlowLog, RedisTarget, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4667_redis_timings_are_app_only_ephemeral_and_bound_to_the_source() -> Result<(), prost::DecodeError> {
    let source = RedisTarget {
        workspace_created_ms: 17,
        ..Default::default()
    };
    let body = Body::ReadRedisSlowLog(source.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_redis_slow_log"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        body: Some(body),
        ..Default::default()
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 403);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let result = CommandResult {
        result: Some(Outcome::RedisSlowLog(RedisSlowLog {
            target: Some(source),
            entries: vec![
                RedisSlowEntry {
                    id: 1,
                    unix_seconds: 27,
                    duration_us: 19,
                },
                RedisSlowEntry::default(),
            ],
        })),
        ..Default::default()
    };
    let bytes = result.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 250);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, result);
    Ok(())
}
