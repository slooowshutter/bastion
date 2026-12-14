use bastion_protocol::pb::{
    Command, CommandResult, ReadRedisStream, RedisStreamId, RedisStreamPage, command::Body, command_result::Result as Outcome,
};
use prost::{Message, encoding};

#[test]
fn e4006_stream_reads_stay_private_and_preserve_uint64_cursor() -> Result<(), prost::DecodeError> {
    let read = ReadRedisStream {
        source: None,
        before: Some(RedisStreamId {
            milliseconds: u64::MAX,
            sequence: u64::MAX,
        }),
    };
    let body = Body::ReadRedisStream(read.clone());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_redis_stream"));
    assert!(rule.beside && rule.app_only && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 380);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let response = CommandResult {
        result: Some(Outcome::RedisStreamPage(RedisStreamPage {
            request: Some(read),
            ..Default::default()
        })),
        ..Default::default()
    };
    let bytes = response.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 235);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    Ok(())
}
