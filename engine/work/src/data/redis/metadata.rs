//! Measure a checked selection in order without ever asking for key contents.

use std::collections::HashSet;

use bastion_core::EngineError;
use bastion_core::limits::{DATA_CELL_MAX_BYTES, DATA_PAGE_ROWS, DATA_QUERY_TIMEOUT, DATA_RESULT_BYTES};
use bastion_protocol::pb::{self, ErrorCode};
use prost::Message;
use tokio::time::timeout;

use super::{Client, Engine, Reply, bounded, changed, failed, kind, open, problem, request, statistic, unexpected};

impl Engine {
    pub(crate) async fn read_redis_metadata(&self, read: pb::ReadRedisMetadata) -> Result<pb::RedisMetadata, EngineError> {
        let target = validate(&read)?;
        let source = self.redis_source(target).await?;
        let rows = timeout(DATA_QUERY_TIMEOUT, async {
            let mut client = open(&source).await?;
            measure(&mut client, &read.keys).await
        })
        .await
        .map_err(|_| problem("The Redis measurement timed out."))??;
        self.redis_source(target).await?;
        bounded(pb::RedisMetadata { request: Some(read), rows })
    }
}

fn validate(read: &pb::ReadRedisMetadata) -> Result<&pb::RedisTarget, EngineError> {
    if read.keys.len() > DATA_PAGE_ROWS
        || read.keys.iter().any(|key| key.len() > DATA_CELL_MAX_BYTES)
        || read.encoded_len() > DATA_RESULT_BYTES
    {
        return Err(failed(ErrorCode::LimitExceeded, "The Redis selection exceeds the Data size limit."));
    }
    let mut seen = HashSet::with_capacity(read.keys.len());
    if read.keys.is_empty() || !read.keys.iter().all(|key| seen.insert(key.as_slice())) {
        return Err(EngineError::invalid("Choose one or more distinct Redis keys."));
    }
    read.target.as_ref().ok_or_else(changed)
}

async fn measure(client: &mut Client, keys: &[Vec<u8>]) -> Result<Vec<pb::RedisMeasurement>, EngineError> {
    let gone = || pb::RedisMeasurement {
        kind: "none".into(),
        ttl_ms: Some(-2),
        memory_bytes: None,
    };
    let mut rows = Vec::with_capacity(keys.len());
    for name in keys {
        let kind = kind(client, name).await?;
        if kind == "none" {
            rows.push(gone());
            continue;
        }
        let memory_bytes = statistic(client, &[b"MEMORY", b"USAGE", name]).await?;
        rows.push(match request(client, &[b"PTTL", name]).await? {
            // A key can disappear after TYPE. Discard its earlier size too.
            Reply::Integer(-2) => gone(),
            Reply::Integer(ttl) if ttl >= -1 => pb::RedisMeasurement {
                kind,
                ttl_ms: Some(ttl),
                memory_bytes,
            },
            Reply::Error => return Err(problem("Redis refused to read the key lifetime.")),
            _ => return Err(unexpected()),
        });
    }
    Ok(rows)
}

#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../../../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use super::common::engine_world::EngineWorld;
    use super::*;
    use bastion_protocol::pb::{command::Body, command_result::Result as Outcome};
    use tokio::io::{AsyncReadExt, AsyncWriteExt, BufReader};
    use tokio::net::TcpListener;

    type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;
    type Rows = Result<Vec<pb::RedisMeasurement>, EngineError>;

    async fn read(keys: &[Vec<u8>], input: &[u8]) -> TestResult<(Rows, Vec<u8>)> {
        let (reader, mut peer) = tokio::io::duplex(DATA_RESULT_BYTES);
        let mut client: Client = BufReader::new(Box::new(reader));
        peer.write_all(input).await?;
        peer.shutdown().await?;
        let answer = timeout(DATA_QUERY_TIMEOUT, measure(&mut client, keys)).await?;
        drop(client);
        let mut commands = Vec::new();
        peer.read_to_end(&mut commands).await?;
        Ok((answer, commands))
    }

    #[tokio::test]
    async fn e4085_only_measure_in_order_even_for_empty_and_binary_names() -> TestResult {
        let keys = [b"\xff\0".to_vec(), vec![], b"x".to_vec()];
        let (reply, wire) = read(&keys, b"+string\r\n:0\r\n:-1\r\n+ReJSON-RL\r\n:42\r\n:0\r\n+none\r\n").await?;
        let expected = [
            &b"*2\r\n$4\r\nTYPE\r\n$2\r\n\xff\0\r\n"[..],
            b"*3\r\n$6\r\nMEMORY\r\n$5\r\nUSAGE\r\n$2\r\n\xff\0\r\n",
            b"*2\r\n$4\r\nPTTL\r\n$2\r\n\xff\0\r\n",
            b"*2\r\n$4\r\nTYPE\r\n$0\r\n\r\n",
            b"*3\r\n$6\r\nMEMORY\r\n$5\r\nUSAGE\r\n$0\r\n\r\n",
            b"*2\r\n$4\r\nPTTL\r\n$0\r\n\r\n",
            b"*2\r\n$4\r\nTYPE\r\n$1\r\nx\r\n",
        ];
        assert_eq!(wire, expected.concat());
        let rows = reply?;
        let fields: Vec<_> = rows.iter().map(|row| (row.kind.as_str(), row.ttl_ms, row.memory_bytes)).collect();
        assert_eq!(
            fields,
            [
                ("string", Some(-1), Some(0)),
                ("ReJSON-RL", Some(0), Some(42)),
                ("none", Some(-2), None)
            ]
        );
        Ok(())
    }

    #[tokio::test]
    async fn e4085_missing_or_refused_memory_and_mid_read_expiry_never_invent_sizes() -> TestResult {
        let keys = [b"a".to_vec(), b"b".to_vec(), b"c".to_vec()];
        let (reply, _) = read(
            &keys,
            b"+stream\r\n$-1\r\n:31\r\n+set\r\n-DENIED private\r\n:-1\r\n+list\r\n:23\r\n:-2\r\n",
        )
        .await?;
        let rows = reply?;
        assert!(rows.iter().all(|row| row.memory_bytes.is_none()));
        let fields: Vec<_> = rows.iter().map(|row| (row.kind.as_str(), row.ttl_ms)).collect();
        assert_eq!(fields, [("stream", Some(31)), ("set", Some(-1)), ("none", Some(-2))]);
        Ok(())
    }

    #[tokio::test]
    async fn e4085_invalid_second_reply_discards_the_batch_and_never_echoes_diagnostics() -> TestResult {
        let keys = [b"first".to_vec(), b"private".to_vec()];
        for input in [
            "-DENIED private\r\n",
            "+private type\r\n",
            "+hash\r\n:-1\r\n",
            "+hash\r\n:9223372036854775808\r\n",
            "+hash\r\n:0\r\n-DENIED private\r\n",
            "+hash\r\n:0\r\n:-3\r\n",
            "+hash\r\n:0\r\n$-1\r\n",
            "+hash\r\n:0\r\n:1\r",
        ] {
            let (reply, _) = read(&keys, format!("+none\r\n{input}").as_bytes()).await?;
            let error = reply.unwrap_err();
            assert_eq!(error.code, ErrorCode::ToolFailed);
            assert!(!error.message.contains("private"));
        }
        let oversized = format!("+none\r\n+hash\r\n${DATA_RESULT_BYTES}\r\n");
        let (reply, _) = read(&keys, oversized.as_bytes()).await?;
        assert_eq!(reply.unwrap_err().code, ErrorCode::LimitExceeded);
        Ok(())
    }

    #[test]
    fn e4085_validate_distinct_raw_names_and_all_request_limits_before_connecting() -> TestResult {
        let selection = |keys| pb::ReadRedisMetadata {
            target: Some(pb::RedisTarget::default()),
            keys,
        };
        for keys in [vec![], vec![vec![], vec![]], vec![vec![0, 255], vec![0, 255]]] {
            assert_eq!(validate(&selection(keys)).unwrap_err().code, ErrorCode::InvalidArgument);
        }
        let missing = pb::ReadRedisMetadata {
            target: None,
            keys: vec![vec![]],
        };
        assert_eq!(validate(&missing).unwrap_err().code, ErrorCode::FailedPrecondition);
        validate(&selection(vec![vec![], vec![0, 255], vec![255, 0], vec![0; DATA_CELL_MAX_BYTES]]))?;
        let mut keys: Vec<_> = (0..DATA_PAGE_ROWS).map(|index| index.to_be_bytes().to_vec()).collect();
        validate(&selection(keys.clone()))?;
        for key in &mut keys {
            key.resize(DATA_CELL_MAX_BYTES, 0);
        }
        for oversized in [keys, vec![vec![]; DATA_PAGE_ROWS + 1], vec![vec![0; DATA_CELL_MAX_BYTES + 1]]] {
            assert_eq!(validate(&selection(oversized)).unwrap_err().code, ErrorCode::LimitExceeded);
        }
        Ok(())
    }

    #[test]
    fn e4085_only_return_measurements_for_the_exact_source_before_and_after_the_batch() -> TestResult {
        const TYPE: &[u8] = b"*2\r\n$4\r\nTYPE\r\n$0\r\n\r\n";
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let world = rt.block_on(EngineWorld::new("exit 1"));
        let project = rt.block_on(world.project("measure", ""));
        let space = rt.block_on(world.workspace(&project.project_id));
        let path = world.folder(&space.workspace_id).join(".env");
        let listener = rt.block_on(TcpListener::bind("127.0.0.1:0"))?;
        let address = listener.local_addr()?;
        std::fs::write(&path, format!("REDIS_URL=redis://{address}/0\n"))?;
        let sources = rt.block_on(world.engine.list_redis_sources(pb::ListRedisSources {
            workspace_id: space.workspace_id.clone(),
            workspace_created_ms: space.created_ms,
        }))?;
        let [source] = sources.sources.as_slice() else {
            return Err("expected one loopback source".into());
        };
        let mut target = pb::RedisTarget {
            workspace_id: space.workspace_id,
            workspace_created_ms: space.created_ms,
            source_id: source.source_id.clone(),
        };
        let selection = |target| pb::ReadRedisMetadata {
            target: Some(target),
            keys: vec![vec![]],
        };
        let read = selection(target.clone());
        target.workspace_created_ms += 1;
        assert_eq!(
            rt.block_on(world.engine.read_redis_metadata(selection(target))).unwrap_err().code,
            ErrorCode::FailedPrecondition
        );
        for replace in [false, true] {
            let serve = async {
                let (mut peer, _) = listener.accept().await?;
                let mut wire = [0; TYPE.len()];
                peer.read_exact(&mut wire).await?;
                assert_eq!(wire.as_slice(), TYPE);
                if replace {
                    tokio::fs::write(&path, format!("REDIS_URL=redis://{address}/1\n")).await?;
                }
                peer.write_all(b"+none\r\n").await
            };
            let (response, served) = rt.block_on(async {
                timeout(DATA_QUERY_TIMEOUT, async {
                    tokio::join!(world.run(Body::ReadRedisMetadata(read.clone())), serve)
                })
                .await
            })?;
            served?;
            if replace {
                assert!(matches!(response, Err(error) if error.code == ErrorCode::FailedPrecondition as i32));
            } else {
                let Ok(Outcome::RedisMetadata(metadata)) = response else {
                    return Err("expected Redis measurements".into());
                };
                assert_eq!(metadata.request.as_ref(), Some(&read));
                assert_eq!(metadata.rows.len(), read.keys.len());
                assert_eq!(metadata.rows[0].ttl_ms, Some(-2));
            }
        }
        Ok(())
    }
}
