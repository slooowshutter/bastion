//! Fixed RESP2 shapes for stream metadata and messages.

use bastion_core::EngineError;
use bastion_core::limits::{DATA_PAGE_ROWS, DATA_RESULT_BYTES, DATA_SCHEMA_OBJECTS_MAX};
use bastion_protocol::pb::{self, ErrorCode};
use tokio::io::{AsyncBufRead, AsyncRead, AsyncReadExt, AsyncWrite, BufReader, Take};

use super::{bulk, bulk_list, length, line, malformed, marker, send, too_large};

pub(in super::super) async fn groups<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut BufReader<S>,
    key: &[u8],
) -> Result<Vec<pb::RedisStreamGroup>, EngineError> {
    send(stream, &[b"XINFO", b"GROUPS", key]).await?;
    let input = &mut stream.take(DATA_RESULT_BYTES as u64);
    let count = array(input).await?;
    if count > DATA_SCHEMA_OBJECTS_MAX as u64 {
        return Err(too_large());
    }
    let mut groups = Vec::new();
    for _ in 0..count {
        groups.push(group(input).await?);
    }
    Ok(groups)
}

pub(in super::super) async fn entries<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut BufReader<S>,
    key: &[u8],
    end: &[u8],
) -> Result<Vec<pb::RedisStreamEntry>, EngineError> {
    if end != b"+" {
        id(end)?;
    }
    let count = DATA_PAGE_ROWS.to_string();
    send(stream, &[b"XREVRANGE", key, end, b"-", b"COUNT", count.as_bytes()]).await?;
    let input = &mut stream.take(DATA_RESULT_BYTES as u64);
    let rows = array(input).await?;
    if rows > DATA_PAGE_ROWS as u64 {
        return Err(too_large());
    }
    let mut entries = Vec::new();
    let mut remaining = DATA_SCHEMA_OBJECTS_MAX;
    for _ in 0..rows {
        if array(input).await? != 2 {
            return Err(malformed());
        }
        let message = id(&bytes(input).await?)?;
        if (message.milliseconds == 0 && message.sequence == 0) || marker(input).await? != b'*' {
            return Err(malformed());
        }
        let mut pairs = bulk_list(input, remaining, true).await?.into_iter();
        let mut fields = Vec::new();
        while let Some(name) = pairs.next() {
            let value = pairs.next().ok_or_else(malformed)?;
            fields.push(pb::RedisStreamField { name, value });
        }
        if fields.is_empty() {
            return Err(malformed());
        }
        remaining -= fields.len();
        entries.push(pb::RedisStreamEntry { id: Some(message), fields });
    }
    Ok(entries)
}

fn id(value: &[u8]) -> Result<pb::RedisStreamId, EngineError> {
    let split = value.iter().position(|&b| b == b'-').ok_or_else(malformed)?;
    Ok(pb::RedisStreamId {
        milliseconds: length(&value[..split])?,
        sequence: length(&value[split + 1..])?,
    })
}

async fn array<R: AsyncBufRead + Unpin>(input: &mut Take<R>) -> Result<u64, EngineError> {
    match marker(input).await? {
        b'*' => length(&line(input, true).await?),
        b'-' => {
            line(input, false).await?;
            Err(EngineError::new(ErrorCode::ToolFailed, "Redis refused the stream read."))
        }
        _ => Err(malformed()),
    }
}

async fn bytes<R: AsyncBufRead + Unpin>(input: &mut Take<R>) -> Result<Vec<u8>, EngineError> {
    if marker(input).await? != b'$' {
        return Err(malformed());
    }
    bulk(input).await?.ok_or_else(malformed)
}

async fn number<R: AsyncBufRead + Unpin>(input: &mut Take<R>) -> Result<Option<u64>, EngineError> {
    match marker(input).await? {
        b':' => {
            let count = length(&line(input, true).await?)?;
            // RESP2 integers are signed even though IDs contain unsigned halves.
            if count > i64::MAX as u64 {
                return Err(malformed());
            }
            Ok(Some(count))
        }
        b'$' if line(input, true).await? == b"-1" => Ok(None),
        _ => Err(malformed()),
    }
}

async fn group<R: AsyncBufRead + Unpin>(input: &mut Take<R>) -> Result<pb::RedisStreamGroup, EngineError> {
    // Older servers omit entries-read and lag. Never infer lag from pending.
    let width = array(input).await?;
    if !matches!(width, 8 | 10 | 12) {
        return Err(malformed());
    }
    let (mut name, mut consumers, mut pending, mut last_delivered, mut lag) = (None, None, None, None, None);
    let mut read = false;
    for _ in 0..width / 2 {
        match bytes(input).await?.as_slice() {
            b"name" if name.is_none() => name = Some(bytes(input).await?),
            b"consumers" if consumers.is_none() => consumers = Some(number(input).await?.ok_or_else(malformed)?),
            b"pending" if pending.is_none() => pending = Some(number(input).await?.ok_or_else(malformed)?),
            b"last-delivered-id" if last_delivered.is_none() => last_delivered = Some(id(&bytes(input).await?)?),
            b"lag" if lag.is_none() => lag = Some(number(input).await?),
            b"entries-read" if !read => {
                let _ = number(input).await?;
                read = true;
            }
            _ => return Err(malformed()),
        }
    }
    Ok(pb::RedisStreamGroup {
        name: name.ok_or_else(malformed)?,
        consumers: consumers.ok_or_else(malformed)?,
        pending: pending.ok_or_else(malformed)?,
        last_delivered: Some(last_delivered.ok_or_else(malformed)?),
        lag: lag.flatten(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncWriteExt, DuplexStream, duplex};

    type TestResult = Result<(), Box<dyn std::error::Error>>;

    async fn pair(response: &[u8]) -> std::io::Result<(BufReader<DuplexStream>, DuplexStream)> {
        let (reader, mut peer) = duplex(DATA_RESULT_BYTES);
        peer.write_all(response).await?;
        peer.shutdown().await?;
        Ok((BufReader::new(reader), peer))
    }

    const REQUIRED: &[u8] = b"$7\r\npending\r\n:0\r\n$4\r\nname\r\n$2\r\n\0\xff\r\n\
        $17\r\nlast-delivered-id\r\n$3\r\n0-0\r\n$9\r\nconsumers\r\n";
    const LAG: &[u8] = b"$3\r\nlag\r\n";

    #[tokio::test]
    async fn e4006_groups_preserve_unknown_lag_instead_of_deriving_it_from_pending() -> TestResult {
        for (lag, expected) in [(b"$-1\r\n".as_slice(), None), (b":0\r\n", Some(0)), (b":19\r\n", Some(19))] {
            let frame = [
                b"*1\r\n*12\r\n".as_slice(),
                LAG,
                lag,
                REQUIRED,
                b":9223372036854775807\r\n$12\r\nentries-read\r\n$-1\r\n",
            ]
            .concat();
            let (mut client, _peer) = pair(&frame).await?;
            let result = groups(&mut client, b"k").await?;
            assert_eq!(result.len(), 1);
            let group = &result[0];
            assert_eq!(group.name, [0, 0xff]);
            assert_eq!(group.consumers, i64::MAX as u64);
            assert_eq!(group.pending, 0);
            assert_eq!(group.lag, expected);
            assert_eq!(group.last_delivered.as_ref(), Some(&pb::RedisStreamId::default()));
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4006_required_metadata_and_optional_numbers_reject_malformed_or_duplicate_fields() -> TestResult {
        let invalid: &[&[u8]] = &[
            b"$3\r\nlag\r\n:-1\r\n",
            b"$3\r\nlag\r\n:9223372036854775808\r\n",
            b"$3\r\nlag\r\n$1\r\n1\r\n",
            b"$3\r\nlag\r\n*0\r\n",
            b"$12\r\nentries-read\r\n:+1\r\n",
            b"$4\r\nname\r\n$0\r\n\r\n",
            b"$1\r\nx\r\n:0\r\n",
        ];
        for &extra in invalid {
            let frame = [b"*1\r\n*10\r\n".as_slice(), REQUIRED, b":1\r\n", extra].concat();
            let (mut client, _peer) = pair(&frame).await?;
            assert!(groups(&mut client, b"k").await.is_err());
        }
        let duplicate = [b"*1\r\n*12\r\n".as_slice(), REQUIRED, b":0\r\n", LAG, b"$-1\r\n", LAG, b":1\r\n"].concat();
        let null = [b"*1\r\n*8\r\n".as_slice(), REQUIRED, b"$-1\r\n"].concat();
        for bad in [duplicate, null] {
            let (mut client, _peer) = pair(&bad).await?;
            assert!(groups(&mut client, b"k").await.is_err());
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4006_unsigned_ids_and_repeated_empty_fields_preserve_order_and_bytes() -> TestResult {
        let high = format!("{}-{}", u64::MAX, u64::MAX);
        let prefix = format!("*1\r\n*2\r\n${}\r\n{high}\r\n*4\r\n", high.len());
        let reply = [prefix.as_bytes(), b"$0\r\n\r\n$1\r\n\xff\r\n$0\r\n\r\n$0\r\n\r\n"].concat();
        let (mut client, _peer) = pair(&reply).await?;
        let rows = entries(&mut client, b"k", b"+").await?;
        assert_eq!(rows.len(), 1);
        assert_eq!(
            rows[0].id.as_ref().map(|id| (id.milliseconds, id.sequence)),
            Some((u64::MAX, u64::MAX))
        );
        assert_eq!(rows[0].fields.len(), 2);
        assert!(rows[0].fields.iter().all(|field| field.name.is_empty()));
        assert_eq!(rows[0].fields[0].value, [0xff]);
        assert!(rows[0].fields[1].value.is_empty());
        for value in ["", "1", "1-", "-0", "00-1", "0-00", "1--2", "+2-3", "0-18446744073709551616"] {
            assert!(id(value.as_bytes()).is_err());
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4006_stream_pages_refuse_malformed_unbounded_or_partial_messages_as_a_whole() -> TestResult {
        let invalid: &[&[u8]] = &[
            b"*1\r\n*2\r\n$3\r\n0-0\r\n*2\r\n$0\r\n\r\n$0\r\n\r\n",
            b"*1\r\n*2\r\n$3\r\n0-1\r\n*0\r\n",
            b"*1\r\n*2\r\n$3\r\n0-1\r\n*1\r\n$0\r\n\r\n",
            b"*1\r\n*2\r\n$3\r\n0-1\r\n*2\r\n$0\r\n\r\n$-1\r\n",
            b"*1\r\n*2\r\n$3\r\n0-1\r\n*2\r\n*1\r\n$1\r\na\r\n$0\r\n\r\n",
            b"*1\r\n*2\r\n:1\r\n*0\r\n",
            b"*1\r\n*1\r\n$3\r\n0-1\r\n",
            b"-private diagnostic\r\n",
        ];
        for &frame in invalid {
            let (mut client, _peer) = pair(frame).await?;
            let Err(error) = entries(&mut client, b"k", b"+").await else {
                return Err(malformed().into());
            };
            assert_eq!(error.code, ErrorCode::ToolFailed);
            assert!(!error.message.contains("private diagnostic"));
        }
        let (mut client, _peer) = pair(format!("*{}\r\n", DATA_SCHEMA_OBJECTS_MAX + 1).as_bytes()).await?;
        assert!(groups(&mut client, b"k").await.is_err_and(|e| e.code == ErrorCode::LimitExceeded));
        for large in [
            format!("*{}\r\n", DATA_PAGE_ROWS + 1),
            format!("*1\r\n*2\r\n$3\r\n0-1\r\n*2\r\n$0\r\n\r\n${DATA_RESULT_BYTES}\r\n"),
            format!(
                "*2\r\n*2\r\n$3\r\n0-2\r\n*2\r\n$0\r\n\r\n$0\r\n\r\n*2\r\n$3\r\n0-1\r\n*{}\r\n",
                DATA_SCHEMA_OBJECTS_MAX * 2
            ),
        ] {
            let (mut client, _peer) = pair(large.as_bytes()).await?;
            assert!(
                entries(&mut client, b"k", b"+")
                    .await
                    .is_err_and(|e| e.code == ErrorCode::LimitExceeded)
            );
        }
        Ok(())
    }
}
