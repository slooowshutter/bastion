//! Explicit pages of an already selected stream. Each read is independent.

use std::collections::HashSet;

use bastion_core::EngineError;
use bastion_core::limits::{DATA_CELL_MAX_BYTES, DATA_QUERY_TIMEOUT};
use bastion_protocol::pb::{self, ErrorCode};
use tokio::time::timeout;

use super::{Client, Engine, bounded, changed, failed, kind, open, problem, unexpected, wire};

type Id = (u64, u64);

fn id(value: &pb::RedisStreamId) -> Id {
    (value.milliseconds, value.sequence)
}

fn end(before: Option<Id>) -> Result<String, EngineError> {
    match before {
        None => Ok("+".to_owned()),
        Some((0, 0)) => Err(EngineError::invalid("Choose a nonzero Redis stream entry.")),
        Some((ms, 0)) => Ok(format!("{}-{}", ms - 1, u64::MAX)),
        Some((ms, seq)) => Ok(format!("{}-{}", ms, seq - 1)),
    }
}

impl Engine {
    pub(crate) async fn read_redis_stream(&self, read: pb::ReadRedisStream) -> Result<pb::RedisStreamPage, EngineError> {
        let selection = read.source.as_ref().ok_or_else(changed)?;
        if selection.key.len() > DATA_CELL_MAX_BYTES {
            return Err(failed(ErrorCode::LimitExceeded, "The Redis key exceeds the Data key limit."));
        }
        let target = selection.target.as_ref().ok_or_else(changed)?;
        let before = read.before.as_ref().map(id);
        let last = end(before)?;
        let source = self.redis_source(target).await?;
        let mut result = timeout(DATA_QUERY_TIMEOUT, async {
            let mut client = open(&source).await?;
            page(&mut client, &selection.key, before, last.as_bytes()).await
        })
        .await
        .map_err(|_| problem("The Redis stream read timed out."))??;
        self.redis_source(target).await?;
        result.request = Some(read);
        bounded(result)
    }
}

async fn check(client: &mut Client, name: &[u8]) -> Result<(), EngineError> {
    if kind(client, name).await? != "stream" {
        return Err(failed(
            ErrorCode::FailedPrecondition,
            "The Redis stream changed or expired. Open the key again.",
        ));
    }
    Ok(())
}

async fn page(client: &mut Client, name: &[u8], mut before: Option<Id>, last: &[u8]) -> Result<pb::RedisStreamPage, EngineError> {
    check(client, name).await?;
    let groups = if before.is_none() {
        let values = wire::stream::groups(client, name).await?;
        let mut names = HashSet::new();
        if !values.iter().all(|group| names.insert(&group.name)) {
            return Err(unexpected());
        }
        values
    } else {
        Vec::new()
    };
    let entries = wire::stream::entries(client, name, last).await?;
    for entry in &entries {
        let next = id(entry.id.as_ref().ok_or_else(unexpected)?);
        if next == (0, 0) || before.is_some_and(|upper| next >= upper) {
            return Err(unexpected());
        }
        before = Some(next);
    }
    check(client, name).await?;
    Ok(pb::RedisStreamPage {
        request: None,
        groups,
        entries,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_core::limits::{DATA_CONNECT_TIMEOUT, DATA_PAGE_ROWS, DATA_RESULT_BYTES};
    use tokio::io::{AsyncReadExt, AsyncWriteExt, BufReader};

    type TestResult = Result<(), Box<dyn std::error::Error>>;

    #[test]
    fn e4006_exclusive_bound_is_exact_even_at_rollover() -> Result<(), EngineError> {
        assert_eq!(end(None)?, "+");
        assert_eq!(end(Some((0, 1)))?, "0-0");
        assert_eq!(end(Some((1, 0)))?, format!("0-{}", u64::MAX));
        assert_eq!(end(Some((u64::MAX, u64::MAX)))?, format!("{}-{}", u64::MAX, u64::MAX - 1));
        assert!(end(Some((0, 0))).is_err());
        Ok(())
    }

    async fn read(
        input: &[u8],
        before: Option<Id>,
    ) -> Result<(Result<pb::RedisStreamPage, EngineError>, Vec<u8>), Box<dyn std::error::Error>> {
        let (reader, mut peer) = tokio::io::duplex(DATA_RESULT_BYTES);
        let mut client: Client = BufReader::new(Box::new(reader));
        peer.write_all(input).await?;
        peer.shutdown().await?;
        let limit = end(before)?;
        let result = timeout(DATA_CONNECT_TIMEOUT, page(&mut client, b"\xff", before, limit.as_bytes())).await?;
        drop(client);
        let mut output = Vec::new();
        peer.read_to_end(&mut output).await?;
        Ok((result, output))
    }

    const TYPE: &[u8] = b"*2\r\n$4\r\nTYPE\r\n$1\r\n\xff\r\n";
    const GROUPS: &[u8] = b"*3\r\n$5\r\nXINFO\r\n$6\r\nGROUPS\r\n$1\r\n\xff\r\n";
    const STREAM: &[u8] = b"+stream\r\n";
    const EMPTY: &[u8] = b"*0\r\n";
    const ROW: &[u8] = b"*2\r\n$3\r\n3-2\r\n*2\r\n$1\r\na\r\n$0\r\n\r\n";
    const GROUP: &[u8] =
        b"*8\r\n$4\r\nname\r\n$0\r\n\r\n$9\r\nconsumers\r\n:2\r\n$7\r\npending\r\n:1\r\n$17\r\nlast-delivered-id\r\n$3\r\n0-0\r\n";

    fn range(last: &str) -> Vec<u8> {
        let count = DATA_PAGE_ROWS.to_string();
        let mut expected = b"*6\r\n$9\r\nXREVRANGE\r\n$1\r\n\xff\r\n$".to_vec();
        expected.extend(format!("{}\r\n{last}\r\n$1\r\n-\r\n$5\r\nCOUNT\r\n$", last.len()).as_bytes());
        expected.extend(format!("{}\r\n{count}\r\n", count.len()).as_bytes());
        expected
    }

    #[tokio::test]
    async fn e4006_one_read_per_page_groups_only_on_first_and_exact_binary_key() -> TestResult {
        let (first, wire) = read(&[STREAM, b"*1\r\n", GROUP, b"*1\r\n", ROW, STREAM].concat(), None).await?;
        let first = first?;
        assert_eq!(wire, [TYPE, GROUPS, &range("+"), TYPE].concat());
        assert_eq!(first.groups.len(), 1);
        assert!(first.groups[0].lag.is_none());
        assert_eq!(first.entries.len(), 1);
        assert_eq!(first.entries[0].id.as_ref().map(id), Some((3, 2)));
        let (next, wire) = read(&[STREAM, EMPTY, STREAM].concat(), Some((3, 2))).await?;
        assert_eq!(wire, [TYPE, &range("3-1"), TYPE].concat());
        let next = next?;
        assert!(next.entries.is_empty() && next.groups.is_empty());
        Ok(())
    }

    #[tokio::test]
    async fn e4006_reject_duplicate_groups_rows_out_of_order_and_expiry() -> TestResult {
        for (input, cursor) in [
            ([STREAM, b"*2\r\n", GROUP, GROUP].concat(), None),
            ([STREAM, EMPTY, b"*2\r\n", ROW, ROW, STREAM].concat(), None),
            ([STREAM, b"*1\r\n", ROW, STREAM].concat(), Some((3, 2))),
            ([STREAM, b"*1\r\n", ROW, STREAM].concat(), Some((1, 1))),
            ([STREAM, EMPTY, EMPTY, b"+none\r\n"].concat(), None),
            ([STREAM, EMPTY, EMPTY, b"+list\r\n"].concat(), None),
        ] {
            assert!(read(&input, cursor).await?.0.is_err());
        }
        let (answer, wire) = read(b"+set\r\n", None).await?;
        assert!(answer.is_err());
        assert_eq!(wire, TYPE);
        Ok(())
    }
}
