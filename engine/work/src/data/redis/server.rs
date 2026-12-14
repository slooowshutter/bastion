//! Project the fixed INFO reply into typed server figures. Unrecognized
//! data and command diagnostics never leave the host.

use bastion_core::EngineError;
use bastion_core::limits::{DATA_QUERY_TIMEOUT, DATA_SCHEMA_OBJECTS_MAX};
use bastion_protocol::pb::{self, ErrorCode};
use tokio::time::timeout;

use super::{Client, Engine, Reply, bounded, failed, open, problem, request};
use crate::helpers::blocking;

impl Engine {
    pub(crate) async fn read_redis_server(&self, target: pb::RedisTarget) -> Result<pb::RedisServerFacts, EngineError> {
        let source = self.redis_source(&target).await?;
        let mut facts = timeout(DATA_QUERY_TIMEOUT, async {
            let mut client = open(&source).await?;
            inspect(&mut client).await
        })
        .await
        .map_err(|_| problem("The Redis server read timed out."))??;
        self.redis_source(&target).await?;
        facts.target = Some(target);
        bounded(facts)
    }
}

async fn inspect(client: &mut Client) -> Result<pb::RedisServerFacts, EngineError> {
    match request(client, &[b"INFO"]).await? {
        Reply::Bulk(Some(bytes)) => blocking(move || parse(&bytes)).await,
        Reply::Error => Err(problem("Redis refused to report server figures.")),
        _ => Err(invalid()),
    }
}

fn invalid() -> EngineError {
    problem("Redis returned invalid or incomplete server figures.")
}

fn number(bytes: &[u8]) -> Result<u64, EngineError> {
    if bytes.is_empty() || (bytes.len() > 1 && bytes[0] == b'0') || !bytes.iter().all(u8::is_ascii_digit) {
        return Err(invalid());
    }
    std::str::from_utf8(bytes).map_err(|_| invalid())?.parse().map_err(|_| invalid())
}

fn version(raw: &[u8]) -> String {
    let mut parts = raw.split(|b| *b == b'.').map(number);
    match (parts.next(), parts.next(), parts.next(), parts.next()) {
        (Some(Ok(major)), Some(Ok(minor)), Some(Ok(patch)), None) => format!("{major}.{minor}.{patch}"),
        _ => String::new(),
    }
}

fn policy(raw: &[u8]) -> String {
    match std::str::from_utf8(raw) {
        Ok(
            name @ ("noeviction" | "allkeys-lru" | "allkeys-lfu" | "allkeys-random" | "volatile-lru" | "volatile-lfu" | "volatile-random"
            | "volatile-ttl"),
        ) => name.to_owned(),
        _ => String::new(),
    }
}

fn set<T>(field: &mut Option<T>, value: T) -> Result<(), EngineError> {
    if field.replace(value).is_some() {
        return Err(invalid());
    }
    Ok(())
}

fn database(index: &[u8], raw: &[u8]) -> Result<pb::RedisDatabaseFacts, EngineError> {
    let database = number(index)?;
    let (mut keys, mut expiring, mut ttl) = (None, None, None);
    for attribute in raw.split(|b| *b == b',') {
        let mut pair = attribute.splitn(2, |b| *b == b'=');
        let field = match pair.next() {
            Some(b"keys") => &mut keys,
            Some(b"expires") => &mut expiring,
            Some(b"avg_ttl") => &mut ttl,
            _ => continue,
        };
        set(field, number(pair.next().ok_or_else(invalid)?)?)?;
    }
    let keys = keys.ok_or_else(invalid)?;
    let expiring = expiring.ok_or_else(invalid)?;
    if expiring > keys {
        return Err(invalid());
    }
    Ok(pb::RedisDatabaseFacts {
        database,
        keys,
        expiring,
        average_ttl_ms: ttl.filter(|ms| *ms > 0 && expiring > 0),
    })
}

fn parse(bytes: &[u8]) -> Result<pb::RedisServerFacts, EngineError> {
    let mut facts = pb::RedisServerFacts::default();
    let (mut redis, mut valkey, mut eviction) = (None, None, None);
    let mut section: &[u8] = b"";
    let lines = bytes.strip_suffix(b"\n").ok_or_else(invalid)?;
    for line in lines.split(|b| *b == b'\n') {
        let line = line.strip_suffix(b"\r").ok_or_else(invalid)?;
        if line.contains(&b'\r') {
            return Err(invalid());
        }
        if let Some(header) = line.strip_prefix(b"# ") {
            section = header;
            continue;
        }
        let mut parts = line.splitn(2, |b| *b == b':');
        let name = parts.next().ok_or_else(invalid)?;
        let value = parts.next();
        let raw = || value.ok_or_else(invalid);
        let count = || number(raw()?);
        match (section, name) {
            (b"Server", b"redis_version") => set(&mut redis, version(raw()?))?,
            (b"Server", b"valkey_version") => set(&mut valkey, version(raw()?))?,
            (b"Server", b"uptime_in_seconds") => set(&mut facts.uptime_seconds, count()?)?,
            (b"Memory", b"used_memory") => set(&mut facts.used_bytes, count()?)?,
            (b"Memory", b"used_memory_peak") => set(&mut facts.peak_bytes, count()?)?,
            (b"Memory", b"maxmemory") => set(&mut facts.limit_bytes, count()?)?,
            (b"Memory", b"maxmemory_policy") => set(&mut eviction, policy(raw()?))?,
            (b"Stats", b"keyspace_hits") => set(&mut facts.hits, count()?)?,
            (b"Stats", b"keyspace_misses") => set(&mut facts.misses, count()?)?,
            (b"Stats", b"instantaneous_ops_per_sec") => set(&mut facts.commands_per_second, count()?)?,
            (b"Clients", b"connected_clients") => set(&mut facts.connected_clients, count()?)?,
            (b"Clients", b"maxclients") => set(&mut facts.client_limit, count()?)?,
            (b"Clients", b"blocked_clients") => set(&mut facts.blocked_clients, count()?)?,
            (b"Keyspace", [b'd', b'b', index @ ..]) => {
                if facts.databases.len() >= DATA_SCHEMA_OBJECTS_MAX {
                    return Err(failed(ErrorCode::LimitExceeded, "Redis reported too many databases."));
                }
                facts.databases.push(database(index, raw()?)?);
            }
            _ => {}
        }
    }
    facts.redis_version = redis.unwrap_or_default();
    facts.valkey_version = valkey.unwrap_or_default();
    facts.eviction_policy = eviction.unwrap_or_default();
    facts.databases.sort_unstable_by_key(|db| db.database);
    let exceeds = |value: Option<u64>, limit| value.zip(limit).is_some_and(|(n, cap)| n > cap);
    if facts == pb::RedisServerFacts::default()
        || facts.databases.windows(2).any(|pair| pair[0].database == pair[1].database)
        || exceeds(facts.used_bytes, facts.peak_bytes)
        || exceeds(facts.blocked_clients, facts.connected_clients)
        || exceeds(facts.blocked_clients, facts.client_limit)
        || exceeds(facts.connected_clients, facts.client_limit)
    {
        return Err(invalid());
    }
    Ok(facts)
}

#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../../../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use super::common::engine_world::EngineWorld;
    use super::*;
    use bastion_core::limits::DATA_RESULT_BYTES;
    use bastion_protocol::pb::{command::Body, command_result::Result as Outcome};
    use tokio::io::{AsyncReadExt, AsyncWriteExt, BufReader};
    use tokio::net::TcpListener;

    type TestResult = Result<(), Box<dyn std::error::Error>>;
    const INFO: &[u8] = b"*1\r\n$4\r\nINFO\r\n";

    fn bulk(text: &str) -> Vec<u8> {
        format!("${}\r\n{text}\r\n", text.len()).into_bytes()
    }

    async fn read(input: &[u8]) -> Result<Result<pb::RedisServerFacts, EngineError>, Box<dyn std::error::Error>> {
        let (reader, mut peer) = tokio::io::duplex(DATA_RESULT_BYTES);
        let mut client: Client = BufReader::new(Box::new(reader));
        peer.write_all(input).await?;
        peer.shutdown().await?;
        let answer = timeout(DATA_QUERY_TIMEOUT, inspect(&mut client)).await?;
        drop(client);
        let mut commands = Vec::new();
        peer.read_to_end(&mut commands).await?;
        assert_eq!(commands, INFO);
        Ok(answer)
    }

    #[tokio::test]
    async fn e4019_only_report_recognized_figures_from_their_own_sections() -> TestResult {
        let text = concat!(
            "# Server\r\nredis_version:7.4.1\r\nvalkey_version:8.0.0\r\nuptime_in_seconds:0\r\nos:private\r\n\r\n",
            "# Memory\r\nused_memory:12\r\nused_memory_peak:16\r\nmaxmemory:10\r\nmaxmemory_policy:volatile-ttl\r\n",
            "# Stats\r\nkeyspace_hits:18446744073709551615\r\nkeyspace_misses:18446744073709551615\r\n",
            "instantaneous_ops_per_sec:0\r\ntotal_net_input_bytes:123\r\n",
            "# Clients\r\nconnected_clients:2\r\nmaxclients:1000\r\nblocked_clients:1\r\nclient_name:private\r\n",
            "# Replication\r\nredis_version:3.0.0\r\nused_memory:999\r\nkeyspace_hits:private\r\n",
            "# Keyspace\r\ndb10:keys=4,expires=0,avg_ttl=7\r\ndb2:expires=1,keys=3,other=private,avg_ttl=1234\r\n",
        );
        let answer = read(&bulk(text)).await??;
        assert_eq!(
            answer,
            pb::RedisServerFacts {
                target: None,
                redis_version: "7.4.1".into(),
                valkey_version: "8.0.0".into(),
                uptime_seconds: Some(0),
                used_bytes: Some(12),
                peak_bytes: Some(16),
                limit_bytes: Some(10),
                eviction_policy: "volatile-ttl".into(),
                hits: Some(u64::MAX),
                misses: Some(u64::MAX),
                commands_per_second: Some(0),
                connected_clients: Some(2),
                client_limit: Some(1000),
                blocked_clients: Some(1),
                databases: vec![
                    pb::RedisDatabaseFacts {
                        database: 2,
                        keys: 3,
                        expiring: 1,
                        average_ttl_ms: Some(1234)
                    },
                    pb::RedisDatabaseFacts {
                        database: 10,
                        keys: 4,
                        expiring: 0,
                        average_ttl_ms: None
                    },
                ],
            }
        );
        Ok(())
    }

    #[test]
    fn e4019_distinguish_zero_from_absent_and_omit_unsupported_strings() -> TestResult {
        let facts = parse(
            b"# Server\r\nredis_version:7.0.1-private\r\nvalkey_version:1.02.3\r\n\
            # Memory\r\nmaxmemory:0\r\nmaxmemory_policy:private\r\n\
            # Stats\r\nkeyspace_hits:0\r\nkeyspace_misses:0\r\n\
            # Keyspace\r\ndb0:keys=2,expires=1,avg_ttl=0\r\n",
        )?;
        assert_eq!(
            facts,
            pb::RedisServerFacts {
                limit_bytes: Some(0),
                hits: Some(0),
                misses: Some(0),
                databases: vec![pb::RedisDatabaseFacts {
                    database: 0,
                    keys: 2,
                    expiring: 1,
                    average_ttl_ms: None
                }],
                ..Default::default()
            }
        );
        Ok(())
    }

    #[test]
    fn e4019_malformed_duplicate_and_contradictory_fields_are_rejected() {
        for text in [
            "",
            "\r\n",
            "used_memory:7\r\n",
            "# Server\r\nredis_version:1.0\r\n",
            "# Server\r\nredis_version:1.2.3.4\r\n",
            "# Server\r\nvalkey_version:1.2.18446744073709551616\r\n",
            "# Memory\nused_memory:1\r\n",
            "# Memory\r\nused_memory:1",
            "# Memory\r\nused_memory:1\r\r\n",
            "# Memory\r\nused_memory:1\r\nused_memory_peak:0\r\n",
            "# Stats\r\nkeyspace_hits:1\r\n# Stats\r\nkeyspace_hits:1\r\n",
            "# Server\r\nredis_version:private\r\nredis_version:1.2.3\r\n",
            "# Memory\r\nmaxmemory_policy:private\r\nmaxmemory_policy:noeviction\r\n",
            "# Clients\r\nconnected_clients:1\r\nblocked_clients:2\r\n",
            "# Clients\r\nconnected_clients:3\r\nmaxclients:2\r\n",
            "# Keyspace\r\ndb0:keys=1,expires=2\r\n",
            "# Keyspace\r\ndb1:keys=1\r\n",
            "# Keyspace\r\ndb01:keys=1,expires=1\r\n",
            "# Keyspace\r\ndb1:keys=1,expires=1,expires=1\r\n",
            "# Keyspace\r\ndb1:keys=1,expires=1\r\ndb1:keys=0,expires=0\r\n",
        ] {
            assert!(parse(text.as_bytes()).is_err());
        }
        for bad in ["", "+1", "-1", "01", " 1", "1 ", "18446744073709551616", "1.0"] {
            assert!(parse(format!("# Stats\r\nkeyspace_hits:0\r\nkeyspace_misses:{bad}\r\n").as_bytes()).is_err());
            assert!(parse(format!("# Keyspace\r\ndb0:keys=2,expires=1,avg_ttl={bad}\r\n").as_bytes()).is_err());
        }
    }

    #[tokio::test]
    async fn e4019_bound_wire_and_database_count_and_hide_failures() -> TestResult {
        for bytes in [
            b"-ERR private\r\n".to_vec(),
            b"$-1\r\n".to_vec(),
            b"+private\r\n".to_vec(),
            b"$40\r\nprivate\r\n".to_vec(),
            bulk(""),
            bulk("# Memory\r\nused_memory:private\r\n"),
        ] {
            let error = read(&bytes).await?.unwrap_err();
            assert_eq!(error.code, ErrorCode::ToolFailed);
            assert!(!error.message.contains("private"));
        }
        let oversized = format!("${DATA_RESULT_BYTES}\r\n");
        assert_eq!(read(oversized.as_bytes()).await?.unwrap_err().code, ErrorCode::LimitExceeded);
        let mut text = String::from("# Keyspace\r\n");
        for index in 0..DATA_SCHEMA_OBJECTS_MAX {
            text.push_str(&format!("db{index}:keys=0,expires=0\r\n"));
        }
        assert_eq!(read(&bulk(&text)).await??.databases.len(), DATA_SCHEMA_OBJECTS_MAX);
        text.push_str(&format!("db{DATA_SCHEMA_OBJECTS_MAX}:keys=0,expires=0\r\n"));
        assert_eq!(read(&bulk(&text)).await?.unwrap_err().code, ErrorCode::LimitExceeded);
        Ok(())
    }

    #[test]
    fn e4019_only_return_the_exact_discovered_source_even_if_its_address_changes_during_info() -> TestResult {
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let world = rt.block_on(EngineWorld::new("exit 1"));
        let project = rt.block_on(world.project("figures", ""));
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
        let target = pb::RedisTarget {
            workspace_id: space.workspace_id,
            workspace_created_ms: space.created_ms,
            source_id: source.source_id.clone(),
        };
        let mut stale = target.clone();
        stale.workspace_created_ms += 1;
        assert_eq!(
            rt.block_on(world.engine.read_redis_server(stale)).unwrap_err().code,
            ErrorCode::FailedPrecondition
        );
        for replace in [false, true] {
            let serve = async {
                let (mut peer, _) = listener.accept().await?;
                let mut wire = [0; INFO.len()];
                peer.read_exact(&mut wire).await?;
                assert_eq!(wire.as_slice(), INFO);
                if replace {
                    tokio::fs::write(&path, format!("REDIS_URL=redis://{address}/1\n")).await?;
                }
                peer.write_all(&bulk("# Memory\r\nused_memory:12\r\n")).await
            };
            let (response, served) = rt.block_on(async {
                timeout(DATA_QUERY_TIMEOUT, async {
                    tokio::join!(world.run(Body::ReadRedisServer(target.clone())), serve)
                })
                .await
            })?;
            served?;
            if replace {
                assert!(matches!(response, Err(error) if error.code == ErrorCode::FailedPrecondition as i32));
            } else {
                let Ok(Outcome::RedisServerFacts(facts)) = response else {
                    return Err("expected Redis server figures".into());
                };
                assert_eq!(facts.target.as_ref(), Some(&target));
                assert_eq!(facts.used_bytes, Some(12));
            }
        }
        Ok(())
    }
}
