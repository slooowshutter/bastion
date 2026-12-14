use bastion_protocol::pb::{Command, CommandResult, RedisEntries, RedisEntry, command::Body, command_result::Result as Outcome};
use prost::{Message, encoding};

#[test]
fn e3995_collection_pages_are_private_app_reads_and_preserve_empty_fields() -> Result<(), prost::DecodeError> {
    let body = Body::ReadRedisEntries(Default::default());
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "read_redis_entries"));
    assert!(rule.beside && rule.app_only && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    let bytes = command.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 379);
    assert_eq!(Command::decode(bytes.as_slice())?, command);
    let page = RedisEntries {
        entries: vec![RedisEntry {
            field: Some(vec![]),
            value: vec![0, 255],
            score: None,
        }],
        count: 1,
        ..Default::default()
    };
    let response = CommandResult {
        result: Some(Outcome::RedisEntries(page)),
        ..Default::default()
    };
    let bytes = response.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 234);
    assert_eq!(CommandResult::decode(bytes.as_slice())?, response);
    Ok(())
}
