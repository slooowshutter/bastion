//! Exercise actual engine commands against an isolated loopback RESP2 peer.
mod common;

use bastion_core::limits::{DATA_CELL_MAX_BYTES, DATA_CONNECT_TIMEOUT, DATA_PAGE_ROWS};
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
fn e3995_page_reads_bind_binary_keys_to_the_discovered_source() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let project = rt.block_on(world.project("journal", ""));
    let space = rt.block_on(world.workspace(&project.project_id));
    let file = world.folder(&space.workspace_id).join(".env");
    let listener = rt.block_on(TcpListener::bind("127.0.0.1:0"))?;
    let port = listener.local_addr()?.port();
    fs::write(&file, format!("REDIS_URL=redis://127.0.0.1:{port}/0\n"))?;
    let Ok(Outcome::RedisSources(sources)) = rt.block_on(world.run(discover(&space))) else {
        return Err("discovery failed".into());
    };
    assert_eq!(sources.sources.len(), 1);
    let source = &sources.sources[0];
    assert_eq!(source.database, 0);
    assert_eq!(source.port, u32::from(port));
    let target = pb::RedisTarget {
        workspace_id: space.workspace_id.clone(),
        workspace_created_ms: space.created_ms,
        source_id: source.source_id.clone(),
    };
    let name = b"a\0\xff".as_slice();
    let page = |kind: &str, cursor, reverse| {
        Body::ReadRedisEntries(pb::ReadRedisEntries {
            source: Some(pb::ReadRedisKey {
                target: Some(target.clone()),
                key: name.to_vec(),
            }),
            kind: kind.into(),
            cursor,
            reverse,
        })
    };
    let count = DATA_PAGE_ROWS.to_string();
    let hash = rt.block_on(run(
        &world,
        &listener,
        page("hash", u64::MAX, false),
        &[
            (vec![b"TYPE", name], b"+hash\r\n"),
            (vec![b"HLEN", name], b":4\r\n"),
            (
                vec![b"HSCAN", name, u64::MAX.to_string().as_bytes(), b"COUNT", count.as_bytes()],
                b"*2\r\n$1\r\n2\r\n*2\r\n$0\r\n\r\n$2\r\n\xff\0\r\n",
            ),
            (vec![b"HLEN", name], b":4\r\n"),
        ],
    ))?;
    let Outcome::RedisEntries(hash) = hash else {
        return Err("missing hash page".into());
    };
    assert_eq!((hash.count, hash.next_cursor), (4, 2));
    assert_eq!(
        hash.entries,
        [pb::RedisEntry {
            field: Some(vec![]),
            value: vec![255, 0],
            score: None
        }]
    );
    assert_eq!(hash.request.map(Body::ReadRedisEntries), Some(page("hash", u64::MAX, false)));
    let set = rt.block_on(run(
        &world,
        &listener,
        page("set", 0, false),
        &[
            (vec![b"TYPE", name], b"+set\r\n"),
            (vec![b"SCARD", name], b":5\r\n"),
            (vec![b"SSCAN", name, b"0", b"COUNT", count.as_bytes()], b"*2\r\n$1\r\n9\r\n*0\r\n"),
            (vec![b"SCARD", name], b":5\r\n"),
        ],
    ))?;
    assert!(matches!(set,Outcome::RedisEntries(set) if set.next_cursor==9 && set.entries.is_empty()));
    for reverse in [false, true] {
        let (start, stop): (&[u8], &[u8]) = if reverse { (b"-4", b"-3") } else { (b"2", b"3") };
        let result = rt.block_on(run(
            &world,
            &listener,
            page("list", 2, reverse),
            &[
                (vec![b"TYPE", name], b"+list\r\n"),
                (vec![b"LLEN", name], b":4\r\n"),
                (vec![b"LRANGE", name, start, stop], b"*2\r\n$1\r\na\r\n$0\r\n\r\n"),
                (vec![b"LLEN", name], b":4\r\n"),
            ],
        ))?;
        let Outcome::RedisEntries(list) = result else {
            return Err("missing list page".into());
        };
        assert_eq!(list.next_cursor, 0);
        assert_eq!(list.entries.len(), 2);
        assert_eq!(list.entries[usize::from(reverse)].value, b"a");
        assert_eq!(list.entries[usize::from(!reverse)].value, b"");
        let command: &[u8] = if reverse { b"ZREVRANGE" } else { b"ZRANGE" };
        let result = rt.block_on(run(
            &world,
            &listener,
            page("zset", 1, reverse),
            &[
                (vec![b"TYPE", name], b"+zset\r\n"),
                (vec![b"ZCARD", name], b":2\r\n"),
                (
                    vec![command, name, b"1", b"1", b"WITHSCORES"],
                    b"*2\r\n$1\r\n\xff\r\n$5\r\n-1e-2\r\n",
                ),
                (vec![b"ZCARD", name], b":2\r\n"),
            ],
        ))?;
        let Outcome::RedisEntries(sorted) = result else {
            return Err("missing sorted set page".into());
        };
        assert_eq!(
            sorted.entries,
            [pb::RedisEntry {
                field: None,
                value: vec![255],
                score: Some("-1e-2".into())
            }]
        );
    }
    let type_check = || -> Exchange<'_> { (vec![b"TYPE", name], b"+list\r\n") };
    let size = || -> Exchange<'_> { (vec![b"LLEN", name], b":1\r\n") };
    let read = || -> Exchange<'_> { (vec![b"LRANGE", name, b"0", b"0"], b"*1\r\n$0\r\n\r\n") };
    for (command, steps) in [
        (page("hash", 0, false), vec![type_check()]),
        (page("list", 1, false), vec![type_check(), size()]),
        (
            page("list", 0, false),
            vec![type_check(), size(), read(), (vec![b"LLEN", name], b":2\r\n")],
        ),
        (
            page("list", 0, false),
            vec![type_check(), size(), (vec![b"LRANGE", name, b"0", b"0"], b"*0\r\n")],
        ),
    ] {
        let result = rt.block_on(run(&world, &listener, command, &steps));
        assert!(matches!(result,Err(ref message) if message.contains("expired")));
    }
    for command in [
        page("set", 0, true),
        page("string", 0, false),
        page("zset", u64::MAX, false),
        Body::ReadRedisEntries(pb::ReadRedisEntries {
            source: Some(pb::ReadRedisKey {
                target: Some(target.clone()),
                key: vec![0; DATA_CELL_MAX_BYTES + 1],
            }),
            kind: "list".into(),
            ..Default::default()
        }),
    ] {
        assert!(rt.block_on(world.run(command)).is_err());
    }
    fs::write(&file, format!("REDIS_URL=redis://127.0.0.1:{port}/3\n"))?;
    assert!(rt.block_on(world.run(page("list", 0, false))).is_err());
    Ok(())
}
