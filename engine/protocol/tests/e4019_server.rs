use bastion_protocol::pb::{
    Command, CommandResult, RedisDatabaseFacts, RedisServerFacts, RedisTarget, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4019_server_facts_are_private_and_keep_an_absent_count_distinct_from_zero() -> Result<(), prost::DecodeError> {
    let source = RedisTarget {
        workspace_created_ms: 1,
        ..Default::default()
    };
    let body = Body::ReadRedisServer(source.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_redis_server"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        body: Some(body),
        ..Default::default()
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 381);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let response = CommandResult {
        result: Some(Outcome::RedisServerFacts(RedisServerFacts {
            target: Some(source),
            used_bytes: Some(u64::MAX),
            limit_bytes: Some(0),
            peak_bytes: None,
            databases: vec![RedisDatabaseFacts {
                keys: u64::MAX,
                expiring: 1,
                ..Default::default()
            }],
            ..Default::default()
        })),
        ..Default::default()
    };
    let bytes = response.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 236);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    Ok(())
}
