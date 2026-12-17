//! Redis reads initiated by the Mac app. The command grammar is closed:
//! neither discovery nor a Redis reply can choose a command or a new host.

mod entries;
mod metadata;
mod server;
mod slowlog;
mod sources;
mod stream;
mod wire;

use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr};
use std::path::PathBuf;
use std::sync::Mutex;

use bastion_core::EngineError;
use bastion_core::limits::{
    DATA_CELL_FULL_MAX_BYTES, DATA_CELL_MAX_BYTES, DATA_CONNECT_TIMEOUT, DATA_FILTER_VALUE_MAX_BYTES, DATA_QUERY_ROWS_MAX,
    DATA_QUERY_TIMEOUT, DATA_RESULT_BYTES,
};
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb::{self, ErrorCode};
use prost::Message;
use rustls::pki_types::ServerName;
use tokio::io::{AsyncRead, AsyncWrite, BufReader};
use tokio::net::TcpStream;
use tokio::time::timeout;

use super::{Ready, postgres_tls};
use crate::engine::{Engine, failed};
use crate::helpers::lock;
use sources::Source;
use wire::{Reply, request};

#[derive(Default)]
pub(super) struct Sources(Mutex<HashMap<String, Discovery>>);

struct Discovery {
    created: u64,
    project: String,
    folder: PathBuf,
    sources: Vec<Source>,
}

fn changed() -> EngineError {
    failed(
        ErrorCode::FailedPrecondition,
        "The Redis source or workspace changed. Check connections again.",
    )
}

fn problem(message: &'static str) -> EngineError {
    failed(ErrorCode::ToolFailed, message)
}

fn unexpected() -> EngineError {
    problem("Redis returned an unexpected answer.")
}

fn bounded<M: Message>(reply: M) -> Result<M, EngineError> {
    if reply.encoded_len() > DATA_RESULT_BYTES {
        return Err(failed(ErrorCode::LimitExceeded, "The Redis response exceeds the Data size limit."));
    }
    Ok(reply)
}

impl Engine {
    fn redis_ready(&self, id: &str, created: u64) -> Result<Ready, EngineError> {
        if !is_valid_id(id) || created == 0 {
            return Err(EngineError::invalid("Choose a ready workspace."));
        }
        let ready = self.data_ready(id)?;
        let workspace = self.workspace(id)?;
        if workspace.workspace_id != id
            || workspace.created_ms != created
            || workspace.project_id != ready.project.project_id
            || workspace.state != pb::WorkspaceState::Ready as i32
            || workspace.archived_ms != 0
            || workspace.moved_ms != 0
            || !workspace.move_id.is_empty()
            || !workspace.moved_to_host_id.is_empty()
        {
            return Err(changed());
        }
        Ok(ready)
    }

    pub(crate) async fn list_redis_sources(&self, list: pb::ListRedisSources) -> Result<pb::RedisSources, EngineError> {
        self.store_blocking(move |engine| {
            let id = list.workspace_id;
            let created = list.workspace_created_ms;
            let before = engine.redis_ready(&id, created)?;
            let (sources, cut) = sources::discover(&before.folder, &before.project);
            let current = engine.redis_ready(&id, created)?;
            if before.folder != current.folder || before.project.project_id != current.project.project_id {
                return Err(changed());
            }
            let answer = bounded(pb::RedisSources {
                workspace_id: id.clone(),
                workspace_created_ms: created,
                sources: sources.iter().map(|value| value.info.clone()).collect(),
                cut,
            })?;
            let found = Discovery {
                created,
                project: current.project.project_id,
                folder: current.folder,
                sources,
            };
            lock(&engine.inner.data.redis.0).insert(id, found);
            Ok(answer)
        })
        .await
    }

    async fn redis_source(&self, target: &pb::RedisTarget) -> Result<Source, EngineError> {
        if !is_valid_id(&target.source_id) {
            return Err(EngineError::invalid("Choose a Redis connection."));
        }
        let target = target.clone();
        self.store_blocking(move |engine| {
            let ready = engine.redis_ready(&target.workspace_id, target.workspace_created_ms)?;
            let resolve = || {
                let found = lock(&engine.inner.data.redis.0);
                let current = found.get(&target.workspace_id).ok_or_else(changed)?;
                if current.created != target.workspace_created_ms
                    || current.project != ready.project.project_id
                    || current.folder != ready.folder
                {
                    return Err(changed());
                }
                current
                    .sources
                    .iter()
                    .find(|source| source.info.source_id == target.source_id)
                    .cloned()
                    .ok_or_else(changed)
            };
            let source = resolve()?;
            if !sources::unchanged(&ready.folder, &ready.project, &source) {
                return Err(changed());
            }
            // Discovery can replace the selected list during the file read.
            resolve()
        })
        .await
    }

    pub(crate) async fn scan_redis(&self, scan: pb::ScanRedis) -> Result<pb::RedisBatch, EngineError> {
        if scan.pattern.is_empty()
            || scan.pattern.len() > DATA_FILTER_VALUE_MAX_BYTES
            || scan.pattern.chars().any(char::is_control)
            || !matches!(
                scan.kind.as_str(),
                "" | "string" | "hash" | "set" | "zset" | "list" | "stream" | "ReJSON-RL"
            )
        {
            return Err(EngineError::invalid("Choose a valid Redis pattern and type."));
        }
        let target = scan.target.as_ref().ok_or_else(changed)?;
        let source = self.redis_source(target).await?;
        let mut batch = timeout(DATA_QUERY_TIMEOUT, walk(&source, &scan))
            .await
            .map_err(|_| problem("The Redis key scan timed out."))??;
        self.redis_source(target).await?;
        batch.request = Some(scan);
        bounded(batch)
    }

    pub(crate) async fn read_redis_key(&self, read: pb::ReadRedisKey) -> Result<pb::RedisKey, EngineError> {
        if read.key.len() > DATA_CELL_MAX_BYTES {
            return Err(failed(ErrorCode::LimitExceeded, "The Redis key exceeds the Data key limit."));
        }
        let target = read.target.as_ref().ok_or_else(changed)?;
        let source = self.redis_source(target).await?;
        let mut row = timeout(DATA_QUERY_TIMEOUT, key(&source, &read.key))
            .await
            .map_err(|_| problem("The Redis key read timed out."))??;
        self.redis_source(target).await?;
        row.request = Some(read);
        bounded(row)
    }
}

trait RedisStream: AsyncRead + AsyncWrite + Send + Unpin {}
impl<T: AsyncRead + AsyncWrite + Send + Unpin> RedisStream for T {}
type Client = BufReader<Box<dyn RedisStream>>;

async fn connect(source: &Source) -> Result<Client, EngineError> {
    let host = source.info.host.as_str();
    let port = u16::try_from(source.info.port).ok().filter(|n| *n != 0).ok_or_else(changed)?;
    let address = if host.eq_ignore_ascii_case("localhost") {
        Some(IpAddr::V4(Ipv4Addr::LOCALHOST))
    } else {
        host.parse::<IpAddr>().ok()
    };
    if !source.info.tls && !address.is_some_and(|ip| ip.is_loopback()) {
        return Err(problem("Remote Redis connections require TLS."));
    }
    let stream = match address {
        Some(ip) => TcpStream::connect((ip, port)).await,
        None => TcpStream::connect((host, port)).await,
    }
    .map_err(|error| failed(ErrorCode::ToolFailed, format!("Redis connection failed: {}", error.kind())))?;
    let socket: Box<dyn RedisStream> = if source.info.tls {
        let connector = postgres_tls::verified_connector().await?;
        let name = ServerName::try_from(host.to_owned()).map_err(|_| problem("Invalid Redis TLS host name."))?;
        let secured = connector
            .connect(name, stream)
            .await
            .map_err(|_| problem("The Redis TLS handshake or certificate check failed."))?;
        Box::new(secured)
    } else {
        Box::new(stream)
    };
    let mut client = BufReader::new(socket);
    if let Some(password) = &source.password {
        let mut args: Vec<&[u8]> = vec![b"AUTH"];
        if let Some(name) = &source.username {
            args.push(name.expose().as_bytes());
        }
        args.push(password.expose().as_bytes());
        if !matches!(request(&mut client, &args).await?, Reply::Simple(ok) if ok == b"OK") {
            return Err(problem("Redis did not confirm authentication."));
        }
    }
    if source.info.database != 0 {
        let index = source.info.database.to_string();
        if !matches!(request(&mut client, &[b"SELECT", index.as_bytes()]).await?, Reply::Simple(ok) if ok == b"OK") {
            return Err(problem("Redis did not select this database."));
        }
    }
    Ok(client)
}

async fn open(source: &Source) -> Result<Client, EngineError> {
    timeout(DATA_CONNECT_TIMEOUT, connect(source))
        .await
        .map_err(|_| problem("Connecting to Redis timed out."))?
}

// Managed servers and restricted accounts may prohibit these optional statistics.
async fn statistic(client: &mut Client, args: &[&[u8]]) -> Result<Option<u64>, EngineError> {
    match request(client, args).await? {
        Reply::Integer(n) if n >= 0 => Ok(Some(n as u64)),
        Reply::Error | Reply::Bulk(None) => Ok(None),
        _ => Err(unexpected()),
    }
}

async fn walk(source: &Source, scan: &pb::ScanRedis) -> Result<pb::RedisBatch, EngineError> {
    let mut client = open(source).await?;
    let database_size = if scan.cursor == 0 {
        statistic(&mut client, &[b"DBSIZE"]).await?
    } else {
        None
    };
    let cursor = scan.cursor.to_string();
    let count = DATA_QUERY_ROWS_MAX.to_string();
    let mut command: Vec<&[u8]> = vec![
        b"SCAN",
        cursor.as_bytes(),
        b"MATCH",
        scan.pattern.as_bytes(),
        b"COUNT",
        count.as_bytes(),
    ];
    if !scan.kind.is_empty() {
        command.push(b"TYPE");
        command.push(scan.kind.as_bytes());
    }
    let (next_cursor, keys) = scan_items(request(&mut client, &command).await?)?;
    Ok(pb::RedisBatch {
        request: None,
        next_cursor,
        keys,
        database_size,
    })
}

fn scan_items(reply: Reply) -> Result<(u64, Vec<Vec<u8>>), EngineError> {
    let mut response = match reply {
        Reply::Error => return Err(problem("Redis refused the scan. Check access and filter support.")),
        Reply::Array(fields) if fields.len() == 2 => fields.into_iter(),
        _ => return Err(unexpected()),
    };
    let Some(Reply::Bulk(Some(raw))) = response.next() else {
        return Err(unexpected());
    };
    let next_cursor = std::str::from_utf8(&raw)
        .ok()
        .filter(|s| s.bytes().all(|b| b.is_ascii_digit()))
        .and_then(|s| s.parse::<u64>().ok())
        .ok_or_else(unexpected)?;
    let Some(Reply::Array(rows)) = response.next() else {
        return Err(unexpected());
    };
    let keys = rows
        .into_iter()
        .map(|row| match row {
            Reply::Bulk(Some(key)) => Ok(key),
            _ => Err(unexpected()),
        })
        .collect::<Result<Vec<_>, _>>()?;
    Ok((next_cursor, keys))
}

fn gone() -> pb::RedisKey {
    pb::RedisKey {
        kind: "none".into(),
        ttl_ms: Some(-2),
        ..Default::default()
    }
}

async fn kind(client: &mut Client, name: &[u8]) -> Result<String, EngineError> {
    let kind = match request(client, &[b"TYPE", name]).await? {
        Reply::Simple(raw) => String::from_utf8(raw).map_err(|_| unexpected())?,
        Reply::Error => return Err(problem("Redis refused to read the key type.")),
        _ => return Err(unexpected()),
    };
    if kind.is_empty() || kind.len() > DATA_CELL_MAX_BYTES || !kind.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_')) {
        return Err(unexpected());
    }
    Ok(kind)
}

async fn key(source: &Source, name: &[u8]) -> Result<pb::RedisKey, EngineError> {
    let mut client = open(source).await?;
    inspect(&mut client, name).await
}

async fn inspect(client: &mut Client, name: &[u8]) -> Result<pb::RedisKey, EngineError> {
    let kind = kind(client, name).await?;
    if kind == "none" {
        return Ok(gone());
    }
    let memory_bytes = statistic(client, &[b"MEMORY", b"USAGE", name]).await?;
    let mut result = pb::RedisKey {
        kind,
        memory_bytes,
        ..Default::default()
    };
    let size: Option<&[u8]> = match result.kind.as_str() {
        "hash" => Some(b"HLEN"),
        "list" => Some(b"LLEN"),
        "set" => Some(b"SCARD"),
        "zset" => Some(b"ZCARD"),
        "stream" => Some(b"XLEN"),
        _ => None,
    };
    if let Some(command) = size {
        result.element_count = statistic(client, &[command, name]).await?;
    } else if result.kind == "string" {
        // GETRANGE has an inclusive upper bound.
        let end = DATA_CELL_FULL_MAX_BYTES.to_string();
        let mut bytes = match request(client, &[b"GETRANGE", name, b"0", end.as_bytes()]).await? {
            Reply::Bulk(Some(bytes)) if bytes.len() <= DATA_CELL_FULL_MAX_BYTES + 1 => bytes,
            Reply::Error => return Err(problem("Redis refused the string read or the key changed type.")),
            _ => return Err(unexpected()),
        };
        result.cut = bytes.len() > DATA_CELL_FULL_MAX_BYTES;
        bytes.truncate(DATA_CELL_FULL_MAX_BYTES);
        if result.cut {
            // A concurrent replacement can make STRLEN disagree with the prefix.
            result.string_bytes = statistic(client, &[b"STRLEN", name]).await?.filter(|&n| n > bytes.len() as u64);
        }
        result.value = Some(bytes);
    } else if result.kind == "ReJSON-RL" {
        let bytes = match request(client, &[b"JSON.GET", name]).await? {
            Reply::Bulk(None) => return Ok(gone()),
            Reply::Bulk(Some(bytes)) if bytes.len() <= DATA_CELL_FULL_MAX_BYTES => bytes,
            Reply::Bulk(Some(_)) => {
                return Err(failed(
                    ErrorCode::LimitExceeded,
                    "The RedisJSON document exceeds the Data value limit.",
                ));
            }
            Reply::Error => return Err(problem("Redis refused the JSON read or the key changed type.")),
            _ => return Err(unexpected()),
        };
        result.value = Some(
            crate::helpers::blocking(move || {
                // Validate off the async runtime. Never reserialize the value: order,
                // duplicate keys and the exact spelling of numbers are meaningful.
                serde_json::from_slice::<serde_json::Value>(&bytes)
                    .map_err(|_| problem("Redis returned an invalid or unsupported JSON document."))?;
                Ok(bytes)
            })
            .await?,
        );
    }
    result.ttl_ms = Some(match request(client, &[b"PTTL", name]).await? {
        Reply::Integer(-2) => return Ok(gone()),
        Reply::Integer(n) if n >= -1 => n,
        Reply::Error => return Err(problem("Redis refused to read the key lifetime.")),
        _ => return Err(unexpected()),
    });
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    type TestResult = Result<(), Box<dyn std::error::Error>>;

    async fn read(reply: &[u8], expected: &[&[&[u8]]]) -> Result<Result<pb::RedisKey, EngineError>, Box<dyn std::error::Error>> {
        let (reader, mut peer) = tokio::io::duplex(DATA_RESULT_BYTES);
        let mut client: Client = BufReader::new(Box::new(reader));
        peer.write_all(reply).await?;
        peer.shutdown().await?;
        let answer = timeout(DATA_QUERY_TIMEOUT, inspect(&mut client, NAME)).await?;
        drop(client);
        let mut commands = Vec::new();
        peer.read_to_end(&mut commands).await?;
        let mut script = Vec::new();
        for args in expected {
            script.extend(format!("*{}\r\n", args.len()).as_bytes());
            for arg in *args {
                script.push(b'$');
                script.extend(format!("{}\r\n", arg.len()).as_bytes());
                script.extend(*arg);
                script.extend(b"\r\n");
            }
        }
        assert_eq!(commands, script);
        Ok(answer)
    }

    const NAME: &[u8] = b"\xff\0:";
    const TYPE: &[&[u8]] = &[b"TYPE", NAME];
    const MEMORY: &[&[u8]] = &[b"MEMORY", b"USAGE", NAME];
    const GET: &[&[u8]] = &[b"JSON.GET", NAME];
    const TTL: &[&[u8]] = &[b"PTTL", NAME];

    fn string_reply(length: usize, rest: &str) -> Vec<u8> {
        let mut reply = format!("+string\r\n:70\r\n${length}\r\n").into_bytes();
        reply.resize(reply.len() + length, 0xff);
        reply.extend_from_slice(b"\r\n");
        reply.extend_from_slice(rest.as_bytes());
        reply
    }

    #[tokio::test]
    async fn e4048_only_a_truncated_binary_string_requests_its_length_before_expiry() -> TestResult {
        let cap = DATA_CELL_FULL_MAX_BYTES;
        let end = cap.to_string();
        let range: &[&[u8]] = &[b"GETRANGE", NAME, b"0", end.as_bytes()];
        for size in [0, cap - 1, cap] {
            let key = read(&string_reply(size, ":-1\r\n"), &[TYPE, MEMORY, range, TTL]).await??;
            assert!(!key.cut);
            assert_eq!(key.string_bytes, None);
            assert_eq!(key.value.as_ref().map(Vec::len), Some(size));
        }
        let commands = &[TYPE, MEMORY, range, &[b"STRLEN", NAME], TTL];
        for size in [cap as u64 + 1, i64::MAX as u64] {
            let wire = string_reply(cap + 1, &format!(":{size}\r\n:57\r\n"));
            let key = read(&wire, commands).await??;
            assert_eq!(key.kind, "string");
            assert!(key.cut);
            assert!(
                key.value
                    .is_some_and(|bytes| bytes.len() == cap && bytes.iter().all(|&b| b == 0xff))
            );
            assert_eq!(key.string_bytes, Some(size));
            assert_eq!(key.element_count, None);
            assert_eq!(key.memory_bytes, Some(70));
            assert_eq!(key.ttl_ms, Some(57));
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4048_expired_refused_changed_and_invalid_string_lengths() -> TestResult {
        let cap = DATA_CELL_FULL_MAX_BYTES;
        let end = cap.to_string();
        let range: &[&[u8]] = &[b"GETRANGE", NAME, b"0", end.as_bytes()];
        let size: &[&[u8]] = &[b"STRLEN", NAME];
        for reply in [":0", &format!(":{}", cap - 1), &format!(":{cap}"), "$-1", "-ERR denied"] {
            let wire = string_reply(cap + 1, &format!("{reply}\r\n:-1\r\n"));
            let key = read(&wire, &[TYPE, MEMORY, range, size, TTL]).await??;
            assert!(key.cut);
            assert_eq!(key.value.as_ref().map(Vec::len), Some(cap));
            assert_eq!(key.string_bytes, None);
        }
        for length in [0, cap + 1] {
            let wire = string_reply(cap + 1, &format!(":{length}\r\n:-2\r\n"));
            assert_eq!(read(&wire, &[TYPE, MEMORY, range, size, TTL]).await??, gone());
        }
        for bad in [":-1", "+0", ":9223372036854775808", "$1\r\n9"] {
            let wire = string_reply(cap + 1, &format!("{bad}\r\n"));
            assert!(read(&wire, &[TYPE, MEMORY, range, size]).await?.is_err());
        }
        assert!(read(&string_reply(cap + 2, ""), &[TYPE, MEMORY, range]).await?.is_err());
        Ok(())
    }

    #[tokio::test]
    async fn e4038_read_one_matching_size_before_expiry_without_reading_members() -> TestResult {
        for (kind, command) in [
            ("hash", "HLEN"),
            ("list", "LLEN"),
            ("set", "SCARD"),
            ("zset", "ZCARD"),
            ("stream", "XLEN"),
        ] {
            for (reply, count) in [(":12", Some(12)), (":0", Some(0)), ("-ERR disabled", None), ("$-1", None)] {
                let wire = format!("+{kind}\r\n:42\r\n{reply}\r\n:57\r\n");
                let key = read(wire.as_bytes(), &[TYPE, MEMORY, &[command.as_bytes(), NAME], TTL]).await??;
                assert_eq!(key.kind, kind);
                assert_eq!(key.element_count, count);
                assert_eq!(key.ttl_ms, Some(57));
                assert_eq!(key.memory_bytes, Some(42));
                assert!(key.value.is_none());
            }
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4038_expiry_unknown_and_malformed_sizes_never_manufacture_counts() -> TestResult {
        let size: &[&[u8]] = &[b"XLEN", NAME];
        let expired = read(b"+stream\r\n:70\r\n:19\r\n:-2\r\n", &[TYPE, MEMORY, size, TTL]).await??;
        assert_eq!(expired, gone());
        let unknown = read(b"+custom\r\n:42\r\n:-1\r\n", &[TYPE, MEMORY, TTL]).await??;
        assert_eq!(unknown.element_count, None);
        for bad in [":-1", "+0", ":9223372036854775808", "$1\r\n9"] {
            let wire = format!("+stream\r\n:70\r\n{bad}\r\n");
            assert!(read(wire.as_bytes(), &[TYPE, MEMORY, size]).await?.is_err());
        }
        Ok(())
    }

    const HEADER: &[u8] = b"+ReJSON-RL\r\n:431\r\n";

    fn response(payload: &[u8], ttl: &[u8]) -> Vec<u8> {
        let size = format!("{}\r\n", payload.len());
        [HEADER, b"$", size.as_bytes(), payload, b"\r\n", ttl].concat()
    }

    #[tokio::test]
    async fn e4000_preserve_raw_documents_and_recheck_lifetime() -> TestResult {
        for payload in [
            br#"{"n":9007199254740993,"n":1.230e-6}"#.as_slice(),
            b"null",
            br#"[0,[],{},"\u0020"]"#,
        ] {
            let item = read(&response(payload, b":987\r\n"), &[TYPE, MEMORY, GET, TTL]).await??;
            assert_eq!(item.value.as_deref(), Some(payload));
            assert_eq!(item.kind, "ReJSON-RL");
            assert_eq!(item.memory_bytes, Some(431));
            assert_eq!(item.ttl_ms, Some(987));
            assert!(!item.cut);
        }
        let expired = read(&response(b"{}", b":-2\r\n"), &[TYPE, MEMORY, GET, TTL]).await??;
        assert_eq!(expired, gone());
        let lost = read(&[HEADER, b"$-1\r\n"].concat(), &[TYPE, MEMORY, GET]).await??;
        assert_eq!(lost, gone());
        let other = read(b"+unknown\r\n:9\r\n:-1\r\n", &[TYPE, MEMORY, TTL]).await??;
        assert!(other.value.is_none());
        Ok(())
    }

    #[tokio::test]
    async fn e4000_refuse_partial_malformed_oversized_and_denied_documents() -> TestResult {
        let calls = &[TYPE, MEMORY, GET];
        for payload in [b"".as_slice(), b"\xff", b"[] []", b"{bad", b"1e", b"NaN", br#""\uD800""#] {
            let item = read(&response(payload, b""), calls).await?;
            assert!(item.is_err());
        }
        let limit = vec![b' '; DATA_CELL_FULL_MAX_BYTES + 1];
        let item = read(&response(&limit, b""), calls).await?;
        assert!(matches!(item,Err(error) if error.code == ErrorCode::LimitExceeded));
        let denied = read(&[HEADER, b"-ERR confidential detail\r\n"].concat(), calls).await?;
        assert!(matches!(denied,Err(error) if error.code == ErrorCode::ToolFailed && !error.to_string().contains("confidential")));
        Ok(())
    }
}
