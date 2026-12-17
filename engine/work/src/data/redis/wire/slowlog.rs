//! SLOWLOG GET includes command arguments and client information. Only the
//! three public integers of each entry may reach the caller.

use bastion_core::EngineError;
use bastion_core::limits::{DATA_PAGE_ROWS, DATA_RESULT_BYTES};
use bastion_protocol::pb::{self, ErrorCode};
use tokio::io::{AsyncBufRead, AsyncRead, AsyncReadExt, AsyncWrite, BufReader, Take, copy_buf, sink};

use super::{end, length, line, malformed, marker, read_error, send, too_large};

pub(in super::super) async fn entries<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut BufReader<S>,
) -> Result<Vec<pb::RedisSlowEntry>, EngineError> {
    let count = DATA_PAGE_ROWS.to_string();
    send(stream, &[b"SLOWLOG", b"GET", count.as_bytes()]).await?;
    let input = &mut stream.take(DATA_RESULT_BYTES as u64);
    let rows = decimal(input, b'*').await?;
    if rows > DATA_PAGE_ROWS as u64 {
        return Err(too_large());
    }

    let mut entries = Vec::new();
    let mut previous = None;
    for _ in 0..rows {
        let width = decimal(input, b'*').await?;
        if !matches!(width, 4 | 6) {
            return Err(malformed());
        }
        let id = decimal(input, b':').await?;
        if previous.is_some_and(|last| id >= last) {
            return Err(malformed());
        }
        previous = Some(id);
        let unix_seconds = decimal(input, b':').await?;
        let duration_us = decimal(input, b':').await?;
        let arguments = decimal(input, b'*').await?;
        if arguments == 0 {
            return Err(malformed());
        }
        if arguments > input.limit() {
            return Err(too_large());
        }
        for _ in 0..arguments {
            discard_bulk(input).await?;
        }
        if width == 6 {
            discard_bulk(input).await?;
            discard_bulk(input).await?;
        }
        entries.push(pb::RedisSlowEntry {
            id,
            unix_seconds,
            duration_us,
        });
    }
    Ok(entries)
}

async fn decimal<R: AsyncBufRead + Unpin>(input: &mut Take<R>, prefix: u8) -> Result<u64, EngineError> {
    match marker(input).await? {
        b'-' => {
            line(input, false).await?;
            Err(EngineError::new(ErrorCode::ToolFailed, "Redis refused the slow log read."))
        }
        tag if tag == prefix => {
            let value = length(&line(input, true).await?)?;
            if value > i64::MAX as u64 {
                return Err(malformed());
            }
            Ok(value)
        }
        _ => Err(malformed()),
    }
}

async fn discard_bulk<R: AsyncBufRead + Unpin>(input: &mut Take<R>) -> Result<(), EngineError> {
    let size = decimal(input, b'$').await?;
    if input.limit().checked_sub(size).is_none_or(|left| left < 2) {
        return Err(too_large());
    }
    if copy_buf(&mut (&mut *input).take(size), &mut sink()).await.map_err(read_error)? != size {
        return Err(read_error(std::io::ErrorKind::UnexpectedEof.into()));
    }
    end(input).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncWriteExt, duplex};

    type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;
    type Rows = Result<Vec<pb::RedisSlowEntry>, EngineError>;

    async fn read(wire: &[u8]) -> TestResult<Rows> {
        let (client, mut peer) = duplex(DATA_RESULT_BYTES.max(wire.len()));
        peer.write_all(wire).await?;
        peer.shutdown().await?;
        let mut reader = BufReader::new(client);
        let response = entries(&mut reader).await;
        drop(reader);
        let mut commands = Vec::new();
        peer.read_to_end(&mut commands).await?;
        let count = DATA_PAGE_ROWS.to_string();
        let expected = format!("*3\r\n$7\r\nSLOWLOG\r\n$3\r\nGET\r\n${}\r\n{count}\r\n", count.len());
        assert_eq!(commands, expected.as_bytes());
        Ok(response)
    }

    #[tokio::test]
    async fn e4667_both_entry_forms_discard_binary_arguments_and_client_details() -> TestResult {
        let wire = b"*2\r\n*6\r\n:9223372036854775807\r\n:9\r\n:0\r\n*2\r\n\
            $3\r\nGET\r\n$4\r\n\xff\r\n\0\r\n$7\r\nprivate\r\n$0\r\n\r\n\
            *4\r\n:0\r\n:0\r\n:9223372036854775807\r\n*1\r\n$3\r\n\xff\0\xff\r\n";
        let largest = i64::MAX as u64;
        assert_eq!(
            read(wire).await??,
            [
                pb::RedisSlowEntry {
                    id: largest,
                    unix_seconds: 9,
                    duration_us: 0
                },
                pb::RedisSlowEntry {
                    id: 0,
                    unix_seconds: 0,
                    duration_us: largest
                },
            ]
        );
        assert!(read(b"*0\r\n").await??.is_empty());
        Ok(())
    }

    fn entry(id: usize) -> String {
        format!("*4\r\n:{id}\r\n:2\r\n:3\r\n*1\r\n$7\r\nprivate\r\n")
    }

    #[tokio::test]
    async fn e4667_page_size_and_strictly_descending_ids_are_required() -> TestResult {
        let mut wire = format!("*{DATA_PAGE_ROWS}\r\n");
        for id in (0..DATA_PAGE_ROWS).rev() {
            wire.push_str(&entry(id));
        }
        assert_eq!(read(wire.as_bytes()).await??.len(), DATA_PAGE_ROWS);
        let oversized = format!("*{}\r\n", DATA_PAGE_ROWS + 1);
        assert!(matches!(read(oversized.as_bytes()).await?, Err(e) if e.code == ErrorCode::LimitExceeded));
        for after in [entry(1), entry(2), "-ERR private\r\n".into(), "*4\r\n:0\r\n".into()] {
            let invalid = format!("*2\r\n{}{after}", entry(1));
            assert!(matches!(read(invalid.as_bytes()).await?, Err(e) if !e.message.contains("private")));
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4667_invalid_shapes_and_noncanonical_numbers_never_yield_rows_or_diagnostics() -> TestResult {
        for wire in [
            "-ERR private\r\n",
            "*-1\r\n",
            "$1\r\n1\r\n",
            "*00\r\n",
            "*1\r\n*5\r\n:1\r\n:2\r\n:3\r\n*1\r\n$1\r\nX\r\n$0\r\n\r\n",
            "*1\r\n*7\r\n:1\r\n:2\r\n:3\r\n*1\r\n$1\r\nX\r\n$0\r\n\r\n$0\r\n\r\n$0\r\n\r\n",
        ] {
            assert!(matches!(read(wire.as_bytes()).await?, Err(e) if !e.message.contains("private")));
        }
        for value in [
            "",
            "+1",
            "-0",
            "-1",
            "00",
            "01",
            " 1",
            "9223372036854775808",
            "18446744073709551616",
        ] {
            for fields in [
                format!(":{value}\r\n:1\r\n:2"),
                format!(":1\r\n:{value}\r\n:2"),
                format!(":1\r\n:2\r\n:{value}"),
            ] {
                let wire = format!("*1\r\n*4\r\n{fields}\r\n*1\r\n$1\r\nX\r\n");
                assert!(read(wire.as_bytes()).await?.is_err());
            }
        }
        for rest in [
            "*0\r\n",
            "*1\r\n$-1\r\n",
            "*1\r\n:1\r\n",
            "*1\r\n$01\r\nX\r\n",
            "*2\r\n$7\r\nprivate\r\n",
            "*1\r\n$7\r\nprivate\n\r",
            "*1\r\n$7\r\npriva",
        ] {
            let wire = format!("*1\r\n*4\r\n:0\r\n:1\r\n:2\r\n{rest}");
            assert!(read(wire.as_bytes()).await?.is_err());
        }
        for clients in ["", "$0\r\n\r\n", "$-1\r\n$0\r\n\r\n", "$0\r\n\r\n*0\r\n"] {
            let wire = format!("*1\r\n*6\r\n:0\r\n:1\r\n:2\r\n*1\r\n$1\r\nX\r\n{clients}");
            assert!(read(wire.as_bytes()).await?.is_err());
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4667_byte_limit_counts_skipped_payloads_and_every_delimiter() -> TestResult {
        let header = "*1\r\n*4\r\n:1\r\n:2\r\n:3\r\n*1\r\n$";
        let room = DATA_RESULT_BYTES - header.len() - DATA_RESULT_BYTES.to_string().len() - b"\r\n\r\n".len();
        for size in [room, room + 1] {
            let mut wire = format!("{header}{size}\r\n").into_bytes();
            wire.resize(wire.len() + size, 0xff);
            wire.extend_from_slice(b"\r\n");
            let response = read(&wire).await?;
            if size == room {
                assert_eq!(wire.len(), DATA_RESULT_BYTES);
                assert_eq!(response?.len(), 1);
            } else {
                assert!(matches!(response, Err(e) if e.code == ErrorCode::LimitExceeded));
            }
        }
        Ok(())
    }
}
