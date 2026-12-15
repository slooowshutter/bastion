use bastion_protocol::pb::{Command, CommandResult, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3990_redis_commands_are_private_app_reads() -> Result<(), prost::DecodeError> {
    for (number, name, body) in [
        (376, "list_redis_sources", Body::ListRedisSources(Default::default())),
        (377, "scan_redis", Body::ScanRedis(Default::default())),
        (378, "read_redis_key", Body::ReadRedisKey(Default::default())),
    ] {
        let rule = body.rule();
        assert_eq!((rule.protocol, rule.name), (2, name));
        assert!(rule.beside && rule.app_only && !rule.stored && !rule.registry_stored);
        let command = Command {
            command_id: String::new(),
            body: Some(body),
        };
        let bytes = command.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, number);
        assert_eq!(Command::decode(bytes.as_slice())?, command);
    }
    for (number, result) in [
        (231, Outcome::RedisSources(Default::default())),
        (232, Outcome::RedisBatch(Default::default())),
        (233, Outcome::RedisKey(Default::default())),
    ] {
        let response = CommandResult {
            result: Some(result),
            ..Default::default()
        };
        let bytes = response.encode_to_vec();
        assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, number);
        assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    }
    Ok(())
}
