//! Exercise actual engine commands against an isolated loopback RESP2 peer.
mod common;

use bastion_core::limits::{DATA_CELL_FULL_MAX_BYTES, DATA_CONNECT_TIMEOUT, DATA_QUERY_ROWS_MAX};
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome};
use common::engine_world::EngineWorld;
use std::fs;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::runtime::Builder;

type TestResult = Result<(), Box<dyn std::error::Error>>;

fn discover(space: &pb::Workspace) -> Body {
    Body::ListRedisSources(pb::ListRedisSources {
        workspace_id: space.workspace_id.clone(),
        workspace_created_ms: space.created_ms,
    })
}

fn scan(target: &pb::RedisTarget, cursor: u64) -> Body {
    Body::ScanRedis(pb::ScanRedis {
        target: Some(target.clone()),
        cursor,
        pattern: "album:*".into(),
        kind: "string".into(),
    })
}

fn read(target: &pb::RedisTarget) -> Body {
    Body::ReadRedisKey(pb::ReadRedisKey {
        target: Some(target.clone()),
        key: b"album:\0\xff".to_vec(),
    })
}

type Exchange<'a> = (Vec<&'a [u8]>, &'a [u8]);

async fn serve(socket: &TcpListener, replies: &[Exchange<'_>]) -> TestResult {
    let (mut client, _) = socket.accept().await?;
    for (command, response) in replies {
        let mut frame = format!("*{}\r\n", command.len()).into_bytes();
        for arg in command {
            frame.extend(format!("${}\r\n", arg.len()).as_bytes());
            frame.extend(*arg);
            frame.extend(b"\r\n");
        }
        let mut buffer = vec![0; frame.len()];
        client.read_exact(&mut buffer).await?;
        assert!(buffer == frame, "unexpected Redis request");
        client.write_all(response).await?;
    }
    Ok(())
}

async fn run(world: &EngineWorld, socket: &TcpListener, command: Body, replies: &[Exchange<'_>]) -> Result<Outcome, String> {
    let (result, server) = tokio::time::timeout(DATA_CONNECT_TIMEOUT, async {
        tokio::join!(world.run(command), serve(socket, replies))
    })
    .await
    .map_err(|_| "the loopback exchange did not complete")?;
    server.map_err(|_| "loopback exchange failed")?;
    result.map_err(|failure| failure.message)
}

#[test]
fn e3990_explicit_scan_and_key_reads_stay_on_the_discovered_workspace() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let project = rt.block_on(world.project("journal", ""));
    let space = rt.block_on(world.workspace(&project.project_id));
    let file = world.folder(&space.workspace_id).join(".env");
    let listener = rt.block_on(TcpListener::bind("127.0.0.1:0"))?;
    let port = listener.local_addr()?.port();
    fs::write(&file, format!("REDIS_URL=redis://127.0.0.1:{port}/2\n"))?;
    let Ok(Outcome::RedisSources(sources)) = rt.block_on(world.run(discover(&space))) else {
        return Err("discovery failed".into());
    };
    assert_eq!(sources.sources.len(), 1);
    let source = &sources.sources[0];
    assert_eq!(source.database, 2);
    assert_eq!(source.port, u32::from(port));
    let target = pb::RedisTarget {
        workspace_id: space.workspace_id.clone(),
        workspace_created_ms: space.created_ms,
        source_id: source.source_id.clone(),
    };
    let mut stale = target.clone();
    stale.workspace_created_ms += 1;
    assert!(rt.block_on(world.run(scan(&stale, 0))).is_err());
    let mut unsafe_filter = pb::ScanRedis {
        target: Some(target.clone()),
        pattern: "*".into(),
        kind: "not a type".into(),
        ..Default::default()
    };
    assert!(rt.block_on(world.run(Body::ScanRedis(unsafe_filter.clone()))).is_err());
    unsafe_filter.kind.clear();
    unsafe_filter.pattern = "line\nbreak".into();
    assert!(rt.block_on(world.run(Body::ScanRedis(unsafe_filter))).is_err());
    let yes = || -> Exchange<'static> { (vec![b"SELECT", b"2"], b"+OK\r\n") };
    let count = DATA_QUERY_ROWS_MAX.to_string();
    let page = rt.block_on(run(
        &world,
        &listener,
        scan(&target, 0),
        &[
            yes(),
            (vec![b"DBSIZE"], b":24\r\n"),
            (
                vec![b"SCAN", b"0", b"MATCH", b"album:*", b"COUNT", count.as_bytes(), b"TYPE", b"string"],
                b"*2\r\n$2\r\n47\r\n*2\r\n$8\r\nalbum:\0\xff\r\n$8\r\nalbum:\0\xff\r\n",
            ),
        ],
    ))?;
    let Outcome::RedisBatch(batch) = page else {
        return Err("expected a batch".into());
    };
    assert_eq!(batch.next_cursor, 47);
    assert_eq!(batch.database_size, Some(24));
    assert_eq!(batch.keys, vec![b"album:\0\xff".to_vec(); 2]);
    let last = rt.block_on(run(
        &world,
        &listener,
        scan(&target, 47),
        &[
            yes(),
            (
                vec![b"SCAN", b"47", b"MATCH", b"album:*", b"COUNT", count.as_bytes(), b"TYPE", b"string"],
                b"*2\r\n$1\r\n0\r\n*0\r\n",
            ),
        ],
    ))?;
    assert!(matches!(last, Outcome::RedisBatch(batch) if batch.next_cursor == 0 && batch.keys.is_empty()));
    let name = b"album:\0\xff";
    let max = DATA_CELL_FULL_MAX_BYTES.to_string();
    for ttl in [b":1234\r\n".as_slice(), b":-2\r\n"] {
        let key = rt.block_on(run(
            &world,
            &listener,
            read(&target),
            &[
                yes(),
                (vec![b"TYPE", name], b"+string\r\n"),
                (vec![b"MEMORY", b"USAGE", name], b"-ERR unsupported\r\n"),
                (vec![b"GETRANGE", name, b"0", max.as_bytes()], b"$3\r\n\0\xffx\r\n"),
                (vec![b"PTTL", name], ttl),
            ],
        ))?;
        let Outcome::RedisKey(result) = key else {
            return Err("expected one key".into());
        };
        assert_eq!(result.memory_bytes, None);
        if ttl == b":-2\r\n" {
            assert_eq!(result.kind, "none");
            assert!(result.value.is_none());
        } else {
            assert_eq!(result.ttl_ms, Some(1234));
            assert_eq!(result.value.as_deref(), Some(b"\0\xffx".as_slice()));
        }
    }
    let failure = rt.block_on(run(
        &world,
        &listener,
        read(&target),
        &[(vec![b"SELECT", b"2"], b"-ERR Private diagnostic\r\n")],
    ));
    assert!(matches!(failure, Err(ref reason) if reason.contains("database") && !reason.contains("Private diagnostic")));
    fs::write(&file, format!("REDIS_URL=redis://127.0.0.1:{port}/3\n"))?;
    assert!(rt.block_on(world.run(read(&target))).is_err());
    fs::write(&file, format!("REDIS_URL=redis://127.0.0.1:{port}/2\n"))?;
    let Ok(Outcome::RedisSources(fresh)) = rt.block_on(world.run(discover(&space))) else {
        return Err("second discovery failed".into());
    };
    assert_ne!(fresh.sources[0].source_id, target.source_id);
    assert!(rt.block_on(world.run(read(&target))).is_err());
    world.set_state(&space.workspace_id, pb::WorkspaceState::Archived);
    assert!(rt.block_on(world.run(discover(&space))).is_err());
    Ok(())
}
