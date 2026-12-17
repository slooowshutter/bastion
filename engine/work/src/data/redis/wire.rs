//! RESP2 for fixed read-only commands. The command, never the input,
//! chooses the shape of a nested array.

pub(super) mod slowlog;
pub(super) mod stream;

use bastion_core::EngineError;
use bastion_core::limits::{DATA_PAGE_ROWS, DATA_RESULT_BYTES, DATA_SCHEMA_OBJECTS_MAX};
use bastion_protocol::pb::ErrorCode;
use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, BufReader, Take};

pub(super) enum Reply {
    Simple(Vec<u8>),
    Integer(i64),
    Bulk(Option<Vec<u8>>),
    Array(Vec<Reply>),
    Error,
}

pub(super) async fn request<S: AsyncRead + AsyncWrite + Unpin>(stream: &mut BufReader<S>, args: &[&[u8]]) -> Result<Reply, EngineError> {
    send(stream, args).await?;
    if args[0] == b"HSCAN" {
        read_reply(stream, true).await
    } else {
        reply(stream).await
    }
}

pub(super) async fn flat<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut BufReader<S>,
    args: &[&[u8]],
) -> Result<Vec<Vec<u8>>, EngineError> {
    let pairs = if args.len() == 4 && args[0] == b"LRANGE" {
        false
    } else if args.len() == 5 && matches!(args[0], b"ZRANGE" | b"ZREVRANGE") && args[4] == b"WITHSCORES" {
        true
    } else {
        return Err(EngineError::invalid("Expected a Redis collection range request."));
    };
    send(stream, args).await?;
    let input = &mut stream.take(DATA_RESULT_BYTES as u64);
    match marker(input).await? {
        b'*' => bulk_list(input, DATA_PAGE_ROWS, pairs).await,
        b'-' => {
            line(input, false).await?;
            Err(EngineError::new(ErrorCode::ToolFailed, "Redis refused the collection read."))
        }
        _ => Err(malformed()),
    }
}

async fn send<S: AsyncWrite + Unpin>(stream: &mut S, args: &[&[u8]]) -> Result<(), EngineError> {
    if args.is_empty() || args[0].is_empty() {
        return Err(EngineError::invalid("A Redis request needs a command."));
    }
    // Only the lengths enter formatted strings. In particular AUTH data
    // stays in its original storage and keys may contain arbitrary bytes.
    stream
        .write_all(format!("*{}\r\n", args.len()).as_bytes())
        .await
        .map_err(write_error)?;
    for arg in args {
        stream
            .write_all(format!("${}\r\n", arg.len()).as_bytes())
            .await
            .map_err(write_error)?;
        stream.write_all(arg).await.map_err(write_error)?;
        stream.write_all(b"\r\n").await.map_err(write_error)?;
    }
    stream.flush().await.map_err(write_error)
}

fn write_error(_: std::io::Error) -> EngineError {
    EngineError::new(ErrorCode::ToolFailed, "Could not send the Redis request.")
}

fn read_error(error: std::io::Error) -> EngineError {
    let reason = match error.kind() {
        std::io::ErrorKind::UnexpectedEof => "Redis closed the connection before completing its response.",
        _ => "Could not read the Redis response.",
    };
    EngineError::new(ErrorCode::ToolFailed, reason)
}

fn malformed() -> EngineError {
    EngineError::new(ErrorCode::ToolFailed, "Redis returned a malformed response.")
}

fn too_large() -> EngineError {
    EngineError::new(ErrorCode::LimitExceeded, "The Redis response exceeds the data limit.")
}

fn length(bytes: &[u8]) -> Result<u64, EngineError> {
    if bytes.is_empty() || !bytes.iter().all(u8::is_ascii_digit) || (bytes.len() > 1 && bytes[0] == b'0') {
        return Err(malformed());
    }
    std::str::from_utf8(bytes)
        .map_err(|_| malformed())?
        .parse()
        .map_err(|_| too_large())
}

// A single Take covers all prefixes, decimal lengths, delimiters and payloads.
// Neither array nor bulk allocation is sized from a server-provided length.
async fn reply<R: AsyncBufRead + Unpin>(stream: R) -> Result<Reply, EngineError> {
    read_reply(stream, false).await
}

async fn read_reply<R: AsyncBufRead + Unpin>(stream: R, pairs: bool) -> Result<Reply, EngineError> {
    let input = &mut stream.take(DATA_RESULT_BYTES as u64);
    match marker(input).await? {
        b'+' => Ok(Reply::Simple(line(input, true).await?)),
        b'-' => {
            line(input, false).await?;
            Ok(Reply::Error)
        }
        b':' => {
            let bytes = line(input, true).await?;
            let number = std::str::from_utf8(&bytes)
                .map_err(|_| malformed())?
                .parse()
                .map_err(|_| malformed())?;
            Ok(Reply::Integer(number))
        }
        b'$' => Ok(Reply::Bulk(bulk(input).await?)),
        b'*' => scan(input, pairs).await,
        _ => Err(malformed()),
    }
}

async fn marker<R: AsyncRead + Unpin>(input: &mut Take<R>) -> Result<u8, EngineError> {
    if input.limit() == 0 {
        return Err(too_large());
    }
    input.read_u8().await.map_err(read_error)
}

async fn end<R: AsyncRead + Unpin>(input: &mut Take<R>) -> Result<(), EngineError> {
    if marker(input).await? != b'\r' || marker(input).await? != b'\n' {
        return Err(malformed());
    }
    Ok(())
}

// Redis error lines can echo commands or data. Consume them without
// copying their text into either the reply or a diagnostic.
async fn line<R: AsyncBufRead + Unpin>(input: &mut Take<R>, keep: bool) -> Result<Vec<u8>, EngineError> {
    let mut bytes = Vec::new();
    let mut empty = true;
    loop {
        if input.limit() == 0 {
            return Err(too_large());
        }
        let chunk = input.fill_buf().await.map_err(read_error)?;
        if chunk.is_empty() {
            return Err(read_error(std::io::ErrorKind::UnexpectedEof.into()));
        }
        let boundary = chunk.iter().position(|byte| matches!(byte, b'\r' | b'\n'));
        let size = boundary.unwrap_or(chunk.len());
        if keep {
            bytes.extend_from_slice(&chunk[..size]);
        }
        input.consume(size);
        empty &= size == 0;
        if boundary.is_some() {
            end(input).await?;
            if !keep && empty {
                return Err(malformed());
            }
            return Ok(bytes);
        }
    }
}

async fn bulk<R: AsyncBufRead + Unpin>(input: &mut Take<R>) -> Result<Option<Vec<u8>>, EngineError> {
    let header = line(input, true).await?;
    if header == b"-1" {
        return Ok(None);
    }
    let size = length(&header)?;
    if input.limit().checked_sub(size).is_none_or(|left| left < 2) {
        return Err(too_large());
    }
    let mut bytes = Vec::new();
    if (&mut *input).take(size).read_to_end(&mut bytes).await.map_err(read_error)? as u64 != size {
        return Err(read_error(std::io::ErrorKind::UnexpectedEof.into()));
    }
    end(input).await?;
    Ok(Some(bytes))
}

async fn scan<R: AsyncBufRead + Unpin>(input: &mut Take<R>, pairs: bool) -> Result<Reply, EngineError> {
    if line(input, true).await? != b"2" || marker(input).await? != b'$' {
        return Err(malformed());
    }
    let cursor = bulk(input).await?.ok_or_else(malformed)?;
    if marker(input).await? != b'*' {
        return Err(malformed());
    }
    let keys = bulk_list(input, DATA_SCHEMA_OBJECTS_MAX, pairs)
        .await?
        .into_iter()
        .map(|bytes| Reply::Bulk(Some(bytes)))
        .collect();
    Ok(Reply::Array(vec![Reply::Bulk(Some(cursor)), Reply::Array(keys)]))
}

async fn bulk_list<R: AsyncBufRead + Unpin>(input: &mut Take<R>, max_entries: usize, pairs: bool) -> Result<Vec<Vec<u8>>, EngineError> {
    let count = length(&line(input, true).await?)?;
    let width = if pairs { 2 } else { 1 };
    if count.div_ceil(width) > max_entries as u64 {
        return Err(too_large());
    }
    if !count.is_multiple_of(width) {
        return Err(malformed());
    }
    let mut keys = Vec::new();
    for _ in 0..count {
        if marker(input).await? != b'$' {
            return Err(malformed());
        }
        let key = bulk(input).await?.ok_or_else(malformed)?;
        keys.push(key);
    }
    Ok(keys)
}

#[cfg(test)]
mod e3995_tests {
    use super::*;
    use tokio::net::{TcpListener, TcpStream};

    async fn pair(response: &[u8]) -> std::io::Result<(BufReader<TcpStream>, TcpStream)> {
        let listener = TcpListener::bind(("127.0.0.1", 0)).await?;
        let (client, (mut server, _)) = tokio::try_join!(TcpStream::connect(listener.local_addr()?), listener.accept())?;
        server.write_all(response).await?;
        server.shutdown().await?;
        Ok((BufReader::new(client), server))
    }

    #[tokio::test]
    async fn e3995_flat_preserves_empty_members_binary_keys_and_scores() -> Result<(), Box<dyn std::error::Error>> {
        let (mut client, mut server) = pair(b"*2\r\n$0\r\n\r\n$3\r\n\xff\0x\r\n*2\r\n$0\r\n\r\n$4\r\n-0.1\r\n*0\r\n").await?;
        let list = flat(&mut client, &[b"LRANGE", b"\x00", b"-2", b"-1"]).await?;
        let scores = flat(&mut client, &[b"ZREVRANGE", b"", b"0", b"0", b"WITHSCORES"]).await?;
        let empty = flat(&mut client, &[b"ZRANGE", b"k", b"0", b"0", b"WITHSCORES"]).await?;
        assert_eq!(list, [Vec::new(), b"\xff\0x".to_vec()]);
        assert_eq!(scores, [Vec::new(), b"-0.1".to_vec()]);
        assert!(empty.is_empty());
        drop(client);
        let mut frames = Vec::new();
        server.read_to_end(&mut frames).await?;
        assert_eq!(
            frames,
            b"*4\r\n$6\r\nLRANGE\r\n$1\r\n\x00\r\n$2\r\n-2\r\n$2\r\n-1\r\n\
                              *5\r\n$9\r\nZREVRANGE\r\n$0\r\n\r\n$1\r\n0\r\n$1\r\n0\r\n$10\r\nWITHSCORES\r\n\
                              *5\r\n$6\r\nZRANGE\r\n$1\r\nk\r\n$1\r\n0\r\n$1\r\n0\r\n$10\r\nWITHSCORES\r\n"
        );
        Ok(())
    }

    #[tokio::test]
    async fn e3995_flat_rejects_bad_shapes_unsupported_commands_and_oversized_pages() -> Result<(), Box<dyn std::error::Error>> {
        let refused: &[&[&[u8]]] = &[
            &[],
            &[b"LRANGE", b"k", b"0"],
            &[b"ZRANGE", b"k", b"0", b"1"],
            &[b"ZRANGE", b"k", b"0", b"1", b"OTHER"],
            &[b"KEYS", b"*"],
        ];
        let (mut client, mut server) = pair(b"").await?;
        for &args in refused {
            let Err(error) = flat(&mut client, args).await else {
                return Err(malformed().into());
            };
            assert_eq!(error.code, ErrorCode::InvalidArgument);
        }
        drop(client);
        let mut frames = Vec::new();
        server.read_to_end(&mut frames).await?;
        assert!(frames.is_empty());

        let invalid: &[&[u8]] = &[
            b"*1\r\n$0\r\n\r\n",
            b"*2\r\n$-1\r\n",
            b"*2\r\n*0\r\n",
            b"*2\r\n:0\r\n",
            b"*2\r\n$0\r\n\r\n$2\r\nx",
            b"+OK\r\n",
            b"-ERR private diagnostic\r\n",
        ];
        for &bytes in invalid {
            let (mut client, _server) = pair(bytes).await?;
            let Err(error) = flat(&mut client, &[b"ZRANGE", b"k", b"0", b"1", b"WITHSCORES"]).await else {
                return Err(malformed().into());
            };
            assert_eq!(error.code, ErrorCode::ToolFailed);
            assert!(!error.message.contains("private diagnostic"));
        }
        for bytes in [format!("*{}\r\n", DATA_PAGE_ROWS + 1), format!("*1\r\n${DATA_RESULT_BYTES}\r\n")] {
            let (mut client, _server) = pair(bytes.as_bytes()).await?;
            let Err(error) = flat(&mut client, &[b"LRANGE", b"k", b"0", b"1"]).await else {
                return Err(malformed().into());
            };
            assert_eq!(error.code, ErrorCode::LimitExceeded);
        }
        Ok(())
    }

    #[tokio::test]
    async fn e3995_only_hscan_allows_two_bulk_values_per_entry() -> Result<(), Box<dyn std::error::Error>> {
        let values = DATA_SCHEMA_OBJECTS_MAX * 2;
        let mut largest = format!("*2\r\n$1\r\n0\r\n*{values}\r\n");
        largest.push_str(&"$0\r\n\r\n".repeat(values));
        let (mut client, _server) = pair(largest.as_bytes()).await?;
        let Reply::Array(fields) = request(&mut client, &[b"HSCAN", b"k", b"0"]).await? else {
            return Err(malformed().into());
        };
        assert!(matches!(&fields[..], [Reply::Bulk(Some(cursor)), Reply::Array(items)] if cursor == b"0" && items.len() == values));
        for (command, count, code) in [
            (b"HSCAN" as &[u8], values + 2, ErrorCode::LimitExceeded),
            (b"HSCAN", 1, ErrorCode::ToolFailed),
            (b"SSCAN", DATA_SCHEMA_OBJECTS_MAX + 1, ErrorCode::LimitExceeded),
            (b"SCAN", DATA_SCHEMA_OBJECTS_MAX + 1, ErrorCode::LimitExceeded),
        ] {
            let header = format!("*2\r\n$1\r\n0\r\n*{count}\r\n");
            let (mut client, _server) = pair(header.as_bytes()).await?;
            let Err(error) = request(&mut client, &[command, b"k", b"0"]).await else {
                return Err(malformed().into());
            };
            assert_eq!(error.code, code);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn e3990_arguments_are_binary_bulk_strings_and_no_bytes_are_lost() -> Result<(), Box<dyn std::error::Error>> {
        let expected = b"*2\r\n$4\r\nTYPE\r\n$5\r\na\r\n\0\xff\r\n*2\r\n$4\r\nTYPE\r\n$0\r\n\r\n";
        let (client, mut server) = tokio::io::duplex(expected.len());
        server.write_all(b"+string\r\n+none\r\n").await?;
        let mut input = BufReader::with_capacity(1, client);
        let first = request(&mut input, &[b"TYPE", b"a\r\n\0\xff"]).await?;
        let second = request(&mut input, &[b"TYPE", b""]).await?;
        drop(input);
        assert!(matches!(first, Reply::Simple(word) if word == b"string"));
        assert!(matches!(second, Reply::Simple(word) if word == b"none"));
        let mut received = Vec::new();
        server.read_to_end(&mut received).await?;
        assert_eq!(received, expected);
        Ok(())
    }

    #[tokio::test]
    async fn e3990_fragmented_errors_null_empty_and_signed_integer_replies_are_distinct() -> Result<(), EngineError> {
        let wire = b"-ERR private diagnostic\r\n$-1\r\n$0\r\n\r\n:-9223372036854775808\r\n:9223372036854775807\r\n";
        let mut input = BufReader::with_capacity(1, &wire[..]);
        assert!(matches!(reply(&mut input).await?, Reply::Error));
        assert!(matches!(reply(&mut input).await?, Reply::Bulk(None)));
        assert!(matches!(reply(&mut input).await?, Reply::Bulk(Some(bytes)) if bytes.is_empty()));
        assert!(matches!(reply(&mut input).await?, Reply::Integer(i64::MIN)));
        assert!(matches!(reply(&mut input).await?, Reply::Integer(i64::MAX)));
        Ok(())
    }

    #[tokio::test]
    async fn e3990_scan_preserves_empty_pages_duplicate_keys_and_binary_data() -> Result<(), EngineError> {
        let wire = b"*2\r\n$1\r\n7\r\n*0\r\n*2\r\n$1\r\n0\r\n*3\r\n$0\r\n\r\n$4\r\n\0\r\n\xff\r\n$0\r\n\r\n";
        let mut input = BufReader::with_capacity(1, &wire[..]);
        let Reply::Array(first) = reply(&mut input).await? else {
            return Err(malformed());
        };
        assert!(matches!(&first[..], [Reply::Bulk(Some(cursor)), Reply::Array(keys)] if cursor == b"7" && keys.is_empty()));
        let Reply::Array(last) = reply(&mut input).await? else {
            return Err(malformed());
        };
        let [Reply::Bulk(Some(cursor)), Reply::Array(keys)] = &last[..] else {
            return Err(malformed());
        };
        assert_eq!(cursor, b"0");
        assert!(
            matches!(&keys[..], [Reply::Bulk(Some(a)), Reply::Bulk(Some(b)), Reply::Bulk(Some(c))]
            if a.is_empty() && b == b"\0\r\n\xff" && c.is_empty())
        );
        Ok(())
    }

    #[tokio::test]
    async fn e3990_bad_delimiters_numbers_and_scan_shapes_are_rejected_without_echoing_input() {
        let invalid: &[&[u8]] = &[
            b"",
            b"+no newline",
            b"+bad\n",
            b"-private diagnostic\rmessage\r\n",
            b"-\r\n",
            b":\r\n",
            b":1.0\r\n",
            b":9223372036854775808\r\n",
            b":-9223372036854775809\r\n",
            b"?1\r\n",
            b"$-2\r\n",
            b"$+1\r\nx\r\n",
            b"$01\r\nx\r\n",
            b"$3\r\nx",
            b"$3\r\nabc\r",
            b"$1\r\nx\n\r",
            b"*-1\r\n",
            b"*3\r\n",
            b"*2\r\n$-1\r\n*0\r\n",
            b"*2\r\n$1\r\n0\r\n*1\r\n*0\r\n",
            b"*2\r\n$1\r\n0\r\n*1\r\n$-1\r\n",
            b"*2\r\n$1\r\n0\r\n*1\r\n+no\r\n",
        ];
        for &case in invalid {
            let Err(error) = reply(case).await else {
                panic!("Accepted an invalid RESP2 frame")
            };
            assert_eq!(error.code, ErrorCode::ToolFailed);
            assert!(!error.message.contains("private diagnostic"));
        }
    }

    #[tokio::test]
    async fn e3990_one_budget_covers_lengths_delimiters_and_the_whole_array() {
        let mut line = vec![b'+'; DATA_RESULT_BYTES - 2];
        line.extend_from_slice(b"\r\n");
        assert!(matches!(reply(&line[..]).await, Ok(Reply::Simple(_))));
        line.insert(0, b'+');
        let mut batch = b"*2\r\n$1\r\n0\r\n*2\r\n".to_vec();
        let size = DATA_RESULT_BYTES / 2;
        for _ in 0..2 {
            batch.extend_from_slice(format!("${size}\r\n").as_bytes());
            batch.resize(batch.len() + size, b'a');
            batch.extend_from_slice(b"\r\n");
        }
        let count = format!("*2\r\n$1\r\n0\r\n*{}\r\n", DATA_SCHEMA_OBJECTS_MAX + 1);
        for case in [
            &line[..],
            &batch,
            count.as_bytes(),
            b"$18446744073709551615\r\n",
            b"$18446744073709551616\r\n",
        ] {
            let Err(error) = reply(case).await else {
                panic!("Accepted an oversized RESP2 frame")
            };
            assert_eq!(error.code, ErrorCode::LimitExceeded);
        }
    }
}
