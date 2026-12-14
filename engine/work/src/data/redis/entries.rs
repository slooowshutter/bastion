//! Explicit, bounded pages from one already-discovered Redis source.

use bastion_core::EngineError;
use bastion_core::limits::{DATA_CELL_MAX_BYTES, DATA_PAGE_ROWS};
use bastion_protocol::pb::{self, ErrorCode};
use tokio::time::timeout;

use super::{
    Client, DATA_QUERY_TIMEOUT, Engine, bounded, changed, failed, kind, open, problem, request, scan_items, statistic, unexpected, wire,
};

impl Engine {
    pub(crate) async fn read_redis_entries(&self, read: pb::ReadRedisEntries) -> Result<pb::RedisEntries, EngineError> {
        let selection = read.source.as_ref().ok_or_else(changed)?;
        if selection.key.len() > DATA_CELL_MAX_BYTES {
            return Err(failed(ErrorCode::LimitExceeded, "The Redis key exceeds the Data key limit."));
        }
        let length: &[u8] = match read.kind.as_str() {
            "hash" if !read.reverse => b"HLEN",
            "set" if !read.reverse => b"SCARD",
            "list" if i64::try_from(read.cursor).is_ok() => b"LLEN",
            "zset" if i64::try_from(read.cursor).is_ok() => b"ZCARD",
            _ => return Err(EngineError::invalid("Choose a supported Redis collection, order and cursor.")),
        };
        let target = selection.target.as_ref().ok_or_else(changed)?;
        let source = self.redis_source(target).await?;
        let mut page = timeout(DATA_QUERY_TIMEOUT, async {
            let mut client = open(&source).await?;
            entries(&mut client, &selection.key, &read, length).await
        })
        .await
        .map_err(|_| problem("The Redis collection read timed out."))??;
        self.redis_source(target).await?;
        page.request = Some(read);
        bounded(page)
    }
}

fn stale() -> EngineError {
    failed(
        ErrorCode::FailedPrecondition,
        "The Redis collection changed or expired. Open the key again.",
    )
}

async fn size(client: &mut Client, name: &[u8], length: &[u8]) -> Result<u64, EngineError> {
    match statistic(client, &[length, name]).await? {
        Some(0) => Err(stale()),
        Some(count) => Ok(count),
        None => Err(problem("Redis refused the collection size or the key changed type.")),
    }
}

async fn entries(client: &mut Client, name: &[u8], read: &pb::ReadRedisEntries, length: &[u8]) -> Result<pb::RedisEntries, EngineError> {
    if kind(client, name).await? != read.kind {
        return Err(stale());
    }
    let count = size(client, name, length).await?;
    let (next_cursor, entries) = if matches!(read.kind.as_str(), "hash" | "set") {
        let command: &[u8] = if read.kind == "hash" { b"HSCAN" } else { b"SSCAN" };
        let cursor = read.cursor.to_string();
        let limit = DATA_PAGE_ROWS.to_string();
        let reply = request(client, &[command, name, cursor.as_bytes(), b"COUNT", limit.as_bytes()]).await?;
        let (next, data) = scan_items(reply)?;
        (next, decode(&read.kind, data)?)
    } else {
        range(client, name, read, count).await?
    };
    if size(client, name, length).await? != count {
        return Err(stale());
    }
    Ok(pb::RedisEntries {
        request: None,
        count,
        next_cursor,
        entries,
    })
}

async fn range(
    client: &mut Client,
    name: &[u8],
    read: &pb::ReadRedisEntries,
    count: u64,
) -> Result<(u64, Vec<pb::RedisEntry>), EngineError> {
    let offset = read.cursor;
    let remaining = count.checked_sub(offset).filter(|n| *n > 0).ok_or_else(stale)?;
    let take = remaining.min(DATA_PAGE_ROWS as u64);
    let end = offset.checked_add(take).ok_or_else(stale)?;
    let tail = read.kind == "list" && read.reverse;
    let (start, stop) = if tail {
        (format!("-{end}"), format!("-{}", offset.checked_add(1).ok_or_else(stale)?))
    } else {
        (offset.to_string(), end.checked_sub(1).ok_or_else(stale)?.to_string())
    };
    let mut bytes = if read.kind == "list" {
        wire::flat(client, &[b"LRANGE", name, start.as_bytes(), stop.as_bytes()]).await?
    } else {
        let command: &[u8] = if read.reverse { b"ZREVRANGE" } else { b"ZRANGE" };
        wire::flat(client, &[command, name, start.as_bytes(), stop.as_bytes(), b"WITHSCORES"]).await?
    };
    if tail {
        bytes.reverse();
    }
    let entries = decode(&read.kind, bytes)?;
    if entries.len() as u64 != take {
        return Err(stale());
    }
    Ok((if end == count { 0 } else { end }, entries))
}

fn decode(kind: &str, data: Vec<Vec<u8>>) -> Result<Vec<pb::RedisEntry>, EngineError> {
    let mut rows = Vec::new();
    let mut values = data.into_iter();
    while let Some(first) = values.next() {
        let mut row = pb::RedisEntry::default();
        if kind == "hash" {
            row.field = Some(first);
            row.value = values.next().ok_or_else(unexpected)?;
        } else {
            row.value = first;
            if kind == "zset" {
                let score = String::from_utf8(values.next().ok_or_else(unexpected)?).map_err(|_| unexpected())?;
                if !matches!(score.as_str(), "inf" | "-inf" | "+inf") && !score.parse::<f64>().is_ok_and(f64::is_finite) {
                    return Err(unexpected());
                }
                row.score = Some(score);
            }
        }
        rows.push(row);
    }
    Ok(rows)
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_core::limits::{DATA_CONNECT_TIMEOUT, DATA_RESULT_BYTES};
    use tokio::io::{AsyncReadExt, AsyncWriteExt, BufReader};

    #[test]
    fn e3995_scores_and_pairs_require_exact_shapes() -> Result<(), EngineError> {
        for score in ["+inf", "inf", "-inf", "4.9406564584124654e-324", "-4.258", "2e+9"] {
            let entries = decode("zset", vec![vec![], score.as_bytes().to_vec()])?;
            assert_eq!(entries[0].score.as_deref(), Some(score));
        }
        for score in ["", "NaN", "INF", "1e309", "+", "3 0", "0x11"] {
            assert!(decode("zset", vec![vec![], score.as_bytes().to_vec()]).is_err());
        }
        assert!(decode("zset", vec![vec![42]]).is_err());
        assert!(decode("hash", vec![vec![42]]).is_err());
        Ok(())
    }

    #[tokio::test]
    async fn e3995_a_full_page_has_the_next_offset_and_cancelling_a_read_drops_the_stream() -> Result<(), Box<dyn std::error::Error>> {
        let (reader, mut peer) = tokio::io::duplex(DATA_RESULT_BYTES);
        let mut client: Client = BufReader::new(Box::new(reader));
        let read = pb::ReadRedisEntries {
            kind: "list".into(),
            ..Default::default()
        };
        let result = format!("*{}\r\n{}", DATA_PAGE_ROWS, "$0\r\n\r\n".repeat(DATA_PAGE_ROWS));
        peer.write_all(result.as_bytes()).await?;
        let (next, rows) = range(&mut client, b"x", &read, DATA_PAGE_ROWS as u64 + 1).await?;
        assert_eq!(next, DATA_PAGE_ROWS as u64);
        assert_eq!(rows.len(), DATA_PAGE_ROWS);
        let mut wire = vec![0; DATA_RESULT_BYTES];
        let first = peer.read(&mut wire).await?;
        assert!(first > 0);
        let task = tokio::spawn(async move { entries(&mut client, b"x", &read, b"LLEN").await });
        let length = timeout(DATA_CONNECT_TIMEOUT, peer.read(&mut wire)).await??;
        assert!(wire[..length].windows(b"TYPE".len()).any(|s| s == b"TYPE"));
        task.abort();
        assert!(task.await.is_err_and(|e| e.is_cancelled()));
        assert_eq!(timeout(DATA_CONNECT_TIMEOUT, peer.read(&mut wire)).await??, 0);
        Ok(())
    }
}
