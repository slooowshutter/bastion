use bastion_protocol::pb::{
    Command, CommandResult, ReadRedisMetadata, RedisMeasurement, RedisMetadata, RedisTarget, command::Body,
    command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4085_only_the_requesting_app_receives_the_measured_rows_in_order() -> Result<(), prost::DecodeError> {
    let request = ReadRedisMetadata {
        target: Some(RedisTarget {
            workspace_created_ms: 1,
            ..Default::default()
        }),
        keys: vec![vec![0xff, 0], vec![], vec![0]],
    };
    let body = Body::ReadRedisMetadata(request.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_redis_metadata"));
    assert!(rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        body: Some(body),
        ..Default::default()
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 385);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let response = CommandResult {
        result: Some(Outcome::RedisMetadata(RedisMetadata {
            request: Some(request),
            rows: vec![
                RedisMeasurement {
                    kind: "string".into(),
                    ttl_ms: Some(0),
                    memory_bytes: Some(0),
                },
                RedisMeasurement {
                    kind: "hash".into(),
                    ttl_ms: Some(-1),
                    memory_bytes: None,
                },
                RedisMeasurement {
                    kind: "none".into(),
                    ttl_ms: Some(-2),
                    memory_bytes: None,
                },
            ],
        })),
        ..Default::default()
    };
    let bytes = response.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 238);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    Ok(())
}
