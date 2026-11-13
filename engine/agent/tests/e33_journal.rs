//! Acceptance tests of card E33: the journal of a chat. CONTRACTS-3.md section 2.

// A test closes a journal with `drop`, to open it again. The journal of the
// skeleton holds no file yet, and clippy then calls the `drop` useless.
#![allow(clippy::drop_non_drop)]

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use pitwall_agent::journal::{self, Journal, JournalError, Record, RecordRef, Source, crc32};
use pitwall_core::limits::{JOURNAL_RECORD_HEAD, JOURNAL_RECORD_MAX_BYTES};

/// A temp folder and, inside it, the folder of a journal that is not made yet.
fn place() -> (tempfile::TempDir, PathBuf) {
    let temp = tempfile::tempdir().expect("temp dir");
    let dir = temp.path().join("chats").join("5f0c1a2e-7d3b-4c8e-9a41-0b6f2d9e8c11");
    (temp, dir)
}

fn segment(dir: &Path, number: u32) -> PathBuf {
    dir.join(format!("{number:06}.seg"))
}

fn at(segment: u32, offset: u64) -> RecordRef {
    RecordRef { segment, offset }
}

/// The CRC-32 of zlib, bit by bit: the tests do not trust the one of the card.
fn reference_crc(bytes: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for byte in bytes {
        crc ^= u32::from(*byte);
        for _ in 0..8 {
            crc = if crc & 1 == 1 { (crc >> 1) ^ 0xEDB8_8320 } else { crc >> 1 };
        }
    }
    !crc
}

/// One record as the contract lays it out, with any source byte and any length field.
fn record_bytes(source: u8, ts_ms: u64, payload: &[u8]) -> Vec<u8> {
    let mut checked = vec![source];
    checked.extend_from_slice(&ts_ms.to_le_bytes());
    checked.extend_from_slice(payload);
    let mut out = (payload.len() as u32).to_le_bytes().to_vec();
    out.push(source);
    out.extend_from_slice(&ts_ms.to_le_bytes());
    out.extend_from_slice(&reference_crc(&checked).to_le_bytes());
    out.extend_from_slice(payload);
    out
}

fn read_all(dir: &Path, from: RecordRef) -> Vec<Record> {
    journal::read(dir, from)
        .expect("read")
        .map(|record| record.expect("a good record"))
        .collect()
}

fn payloads(records: &[Record]) -> Vec<Vec<u8>> {
    records.iter().map(|record| record.payload.clone()).collect()
}

fn append_to_file(path: &Path, bytes: &[u8]) {
    let mut all = fs::read(path).expect("the segment");
    all.extend_from_slice(bytes);
    fs::write(path, all).expect("write the segment");
}

/// Every file of the folder with its bytes, sorted by name.
fn snapshot(dir: &Path) -> Vec<(String, Vec<u8>)> {
    let mut files: Vec<(String, Vec<u8>)> = fs::read_dir(dir)
        .expect("the folder")
        .map(|entry| {
            let entry = entry.expect("an entry");
            (
                entry.file_name().to_string_lossy().into_owned(),
                fs::read(entry.path()).expect("a file"),
            )
        })
        .collect();
    files.sort();
    files
}

/// A journal with three good records in its first segment, closed. Returns the size of the segment.
fn three_records(dir: &Path) -> u64 {
    let mut journal = Journal::open(dir).expect("open");
    journal.append(Source::Engine, 10, br#"{"pitwall":"process"}"#).expect("append");
    journal.append(Source::Sent, 11, br#"{"type":"user"}"#).expect("append");
    journal.append(Source::Agent, 12, br#"{"type":"result"}"#).expect("append");
    let end = journal.end();
    assert_eq!(end.segment, 1);
    end.offset
}

const THREE: [&[u8]; 3] = [br#"{"pitwall":"process"}"#, br#"{"type":"user"}"#, br#"{"type":"result"}"#];

#[test]
fn e33_crc32_is_the_one_of_zlib() {
    assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
    assert_eq!(crc32(b""), 0);
    assert_eq!(crc32(b"a"), 0xE8B7_BE43);
    let every_byte: Vec<u8> = (0..=255).collect();
    assert_eq!(crc32(&every_byte), 0x2905_8C73);
}

#[test]
fn e33_one_record_has_the_exact_bytes_of_the_contract() {
    let (_temp, dir) = place();
    let mut journal = Journal::open(&dir).expect("open");
    let place = journal.append(Source::Sent, 0x0102_0304_0506_0708, b"{}").expect("append");
    assert_eq!(place, at(1, 0));
    drop(journal);

    let bytes = fs::read(segment(&dir, 1)).expect("the first segment");
    let expected: [u8; 19] = [
        0x02, 0x00, 0x00, 0x00, // the length of the payload
        0x02, // sent
        0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01, // the time
        0xF6, 0x34, 0x8F, 0x45, // the CRC-32 of the nine bytes before and of the payload
        b'{', b'}',
    ];
    assert_eq!(bytes, expected);
    assert_eq!(bytes, record_bytes(2, 0x0102_0304_0506_0708, b"{}"));
    assert_eq!(JOURNAL_RECORD_HEAD, 17);
}

#[test]
fn e33_records_round_trip_across_segments_and_a_record_is_never_split() {
    let (_temp, dir) = place();
    let segment_max = 100u64;
    let mut journal = Journal::open_with(&dir, segment_max).expect("open");

    // Payloads of many sizes: one that is longer than a whole segment, one that is not UTF-8.
    let mut written: Vec<(Source, u64, Vec<u8>)> = Vec::new();
    for index in 0..40u64 {
        let source = [Source::Agent, Source::Sent, Source::Engine][(index % 3) as usize];
        let size = [1usize, 30, 83, 300, 7, 82, 84][(index % 7) as usize];
        let payload: Vec<u8> = (0..size).map(|byte| (byte as u64 * 31 + index) as u8).collect();
        let ts_ms = if index == 5 { u64::MAX } else { 1_794_000_000_000 + index };
        written.push((source, ts_ms, payload));
    }

    // The rule of section 2.2: before a write, a segment that holds the limit or more is full.
    let mut expected = Vec::new();
    let (mut number, mut offset) = (1u32, 0u64);
    for (source, ts_ms, payload) in &written {
        if offset >= segment_max {
            number += 1;
            offset = 0;
        }
        let place = journal.append(*source, *ts_ms, payload).expect("append");
        assert_eq!(place, at(number, offset));
        expected.push(Record {
            source: *source,
            ts_ms: *ts_ms,
            payload: payload.clone(),
            at: place,
        });
        offset += (JOURNAL_RECORD_HEAD + payload.len()) as u64;
    }
    assert!(number > 10, "the test must roll many segments, and it rolled {number}");
    drop(journal);

    assert_eq!(read_all(&dir, at(1, 0)), expected);

    // Each segment file holds exactly its records, back to back.
    for file in 1..=number {
        let bytes = fs::read(segment(&dir, file)).expect("a segment");
        let mut wanted = Vec::new();
        for record in expected.iter().filter(|record| record.at.segment == file) {
            assert_eq!(record.at.offset, wanted.len() as u64);
            wanted.extend(record_bytes(record.source.byte(), record.ts_ms, &record.payload));
        }
        assert_eq!(bytes, wanted, "segment {file}");
    }
    assert!(!segment(&dir, number + 1).exists());
}

#[test]
fn e33_end_is_where_the_next_record_goes() {
    let (_temp, dir) = place();
    let mut journal = Journal::open_with(&dir, 50).expect("open");
    assert_eq!(journal.end(), at(1, 0));
    assert_eq!(journal.cut_at_open(), 0);
    assert!(!segment(&dir, 1).exists(), "no file before the first record");

    assert_eq!(journal.append(Source::Agent, 1, b"0123456789").expect("append"), at(1, 0));
    assert_eq!(journal.end(), at(1, 27));
    // 27 + 17 + 6 = 50: the segment is full now.
    assert_eq!(journal.append(Source::Agent, 2, b"abcdef").expect("append"), at(1, 27));
    assert_eq!(journal.end(), at(2, 0));
    assert!(!segment(&dir, 2).exists(), "the next segment is made by its first record");
    drop(journal);

    // A new open of a journal whose newest segment is full.
    let mut journal = Journal::open_with(&dir, 50).expect("open again");
    assert_eq!(journal.end(), at(2, 0));
    assert_eq!(journal.append(Source::Sent, 3, b"x").expect("append"), at(2, 0));
    assert_eq!(journal.end(), at(2, 18));
    drop(journal);

    // A new open in the middle of a segment goes on there.
    let mut journal = Journal::open_with(&dir, 50).expect("open a third time");
    assert_eq!(journal.end(), at(2, 18));
    assert_eq!(journal.append(Source::Engine, 4, b"yz").expect("append"), at(2, 18));
    drop(journal);

    assert_eq!(payloads(&read_all(&dir, at(1, 0))), [&b"0123456789"[..], b"abcdef", b"x", b"yz"]);
}

#[test]
fn e33_a_torn_tail_of_each_kind_is_cut_at_open_and_the_records_before_it_stay() {
    let good_record = record_bytes(1, 13, b"{\"type\":\"assistant\"}");
    let mut wrong_crc = good_record.clone();
    *wrong_crc.last_mut().expect("a byte") ^= 0x01;
    let mut wrong_time = good_record.clone();
    wrong_time[7] ^= 0x80;
    let mut above_the_limit = ((JOURNAL_RECORD_MAX_BYTES + 1) as u32).to_le_bytes().to_vec();
    above_the_limit.extend_from_slice(&[1u8; 13]);
    above_the_limit.extend_from_slice(b"some payload");

    let tails: Vec<(&str, Vec<u8>)> = vec![
        ("one byte", vec![0x05]),
        ("a head that is short", good_record[..JOURNAL_RECORD_HEAD - 1].to_vec()),
        ("a head with no payload", good_record[..JOURNAL_RECORD_HEAD].to_vec()),
        ("a payload that is short", good_record[..good_record.len() - 1].to_vec()),
        ("a length of 0", record_bytes(1, 13, b"")),
        (
            "a length of 0 and more bytes",
            [record_bytes(1, 13, b""), good_record.clone()].concat(),
        ),
        ("a length above the limit", above_the_limit),
        ("a wrong CRC", wrong_crc),
        ("a time that the CRC does not cover", wrong_time),
        ("a source byte that is no source", record_bytes(9, 13, b"{}")),
        ("a source byte of 0", record_bytes(0, 13, b"{}")),
        ("zeros", vec![0u8; 64]),
    ];
    for (name, tail) in tails {
        let (_temp, dir) = place();
        let good = three_records(&dir);
        append_to_file(&segment(&dir, 1), &tail);

        let mut journal = Journal::open(&dir).unwrap_or_else(|error| panic!("{name}: open: {error}"));
        assert_eq!(fs::metadata(segment(&dir, 1)).expect("the segment").len(), good, "{name}: cut");
        assert_eq!(journal.end(), at(1, good), "{name}: end");
        assert_eq!(journal.cut_at_open(), tail.len() as u64, "{name}: the count of bytes that were cut");
        assert_eq!(payloads(&read_all(&dir, at(1, 0))), THREE, "{name}: the records before");

        let place = journal.append(Source::Agent, 14, b"after").expect("append");
        assert_eq!(place, at(1, good), "{name}: the next record");
        assert_eq!(
            journal.cut_at_open(),
            tail.len() as u64,
            "{name}: it says what the open did, also later"
        );
        drop(journal);
        let all = read_all(&dir, at(1, 0));
        assert_eq!(all.len(), 4, "{name}");
        assert_eq!(all[3].payload, b"after", "{name}");
    }
}

#[test]
fn e33_open_cuts_at_the_first_wrong_record_of_the_newest_segment() {
    let (_temp, dir) = place();
    three_records(&dir);
    // A wrong byte in the payload of the second record: the third one goes too.
    let first_len = (JOURNAL_RECORD_HEAD + THREE[0].len()) as u64;
    let mut bytes = fs::read(segment(&dir, 1)).expect("the segment");
    bytes[first_len as usize + JOURNAL_RECORD_HEAD + 2] ^= 0xFF;
    fs::write(segment(&dir, 1), &bytes).expect("write");

    let journal = Journal::open(&dir).expect("open");
    assert_eq!(journal.end(), at(1, first_len));
    assert_eq!(journal.cut_at_open(), bytes.len() as u64 - first_len);
    assert_eq!(fs::read(segment(&dir, 1)).expect("the segment"), &bytes[..first_len as usize]);
    assert_eq!(payloads(&read_all(&dir, at(1, 0))), [THREE[0]]);
}

#[test]
fn e33_a_good_journal_is_not_changed_by_open() {
    let (_temp, dir) = place();
    let good = three_records(&dir);
    let before = snapshot(&dir);
    let journal = Journal::open(&dir).expect("open");
    assert_eq!(journal.end(), at(1, good));
    assert_eq!(journal.cut_at_open(), 0);
    drop(journal);
    assert_eq!(snapshot(&dir), before);
}

/// A journal of three segments with two records each. Returns the size of one record.
fn three_segments(dir: &Path) -> u64 {
    let payload = [b'p'; 40];
    let size = (JOURNAL_RECORD_HEAD + payload.len()) as u64;
    let mut journal = Journal::open_with(dir, size + 1).expect("open");
    for index in 0..6u64 {
        let place = journal.append(Source::Agent, index, &payload).expect("append");
        assert_eq!(place, at(index as u32 / 2 + 1, (index % 2) * size));
    }
    size
}

#[test]
fn e33_a_wrong_record_in_an_older_segment_is_corrupt_at_read_and_no_file_changes() {
    let (_temp, dir) = place();
    let size = three_segments(&dir);
    let mut bytes = fs::read(segment(&dir, 1)).expect("the first segment");
    let last = bytes.len() - 1;
    bytes[last] ^= 0x10;
    fs::write(segment(&dir, 1), &bytes).expect("write");
    let before = snapshot(&dir);

    // Open does not look at an older segment.
    let journal = Journal::open_with(&dir, size + 1).expect("open");
    assert_eq!(journal.end(), at(4, 0));
    assert_eq!(journal.cut_at_open(), 0);
    drop(journal);
    assert_eq!(snapshot(&dir), before);

    let mut reader = journal::read(&dir, at(1, 0)).expect("read");
    let first = reader.next().expect("the first record").expect("it is good");
    assert_eq!((first.at, first.ts_ms), (at(1, 0), 0));
    match reader.next() {
        Some(Err(JournalError::Corrupt { segment, offset, .. })) => assert_eq!((segment, offset), (1, size)),
        other => panic!("the second record must be Corrupt, and it is {other:?}"),
    }
    assert!(reader.next().is_none(), "nothing after an error");
    assert_eq!(snapshot(&dir), before, "read changes no file");

    // From the next segment on, the journal reads.
    let rest = read_all(&dir, at(2, 0));
    assert_eq!(rest.iter().map(|record| record.ts_ms).collect::<Vec<_>>(), [2, 3, 4, 5]);
    // And a read that starts at the wrong record names it too.
    let mut reader = journal::read(&dir, at(1, size)).expect("read");
    assert!(matches!(
        reader.next(),
        Some(Err(JournalError::Corrupt { segment: 1, offset, .. })) if offset == size
    ));
}

#[test]
fn e33_an_older_segment_that_ends_inside_a_record_is_corrupt_at_read() {
    let (_temp, dir) = place();
    let size = three_segments(&dir);
    let bytes = fs::read(segment(&dir, 2)).expect("the second segment");
    fs::write(segment(&dir, 2), &bytes[..bytes.len() - 5]).expect("write");
    let before = snapshot(&dir);

    let results: Vec<Result<Record, JournalError>> = journal::read(&dir, at(1, 0)).expect("read").collect();
    assert_eq!(results.len(), 4, "three good records, then the error");
    assert!(results[..3].iter().all(|result| result.is_ok()));
    assert!(matches!(
        &results[3],
        Err(JournalError::Corrupt { segment: 2, offset, .. }) if *offset == size
    ));
    assert_eq!(snapshot(&dir), before);
}

#[test]
fn e33_read_starts_at_any_record_and_ends_at_the_end() {
    let (_temp, dir) = place();
    let size = three_segments(&dir);
    let all = read_all(&dir, at(1, 0));
    assert_eq!(all.len(), 6);
    for (index, record) in all.iter().enumerate() {
        assert_eq!(read_all(&dir, record.at), all[index..], "from record {index}");
    }
    assert_eq!(read_all(&dir, at(2, size)).len(), 3);

    // The end of the journal, as `end` gives it, and places after it.
    let journal = Journal::open_with(&dir, size + 1).expect("open");
    assert_eq!(read_all(&dir, journal.end()), []);
    assert_eq!(read_all(&dir, at(3, 2 * size)), []);
    assert_eq!(read_all(&dir, at(9, 0)), []);
}

#[test]
fn e33_read_of_an_empty_folder_gives_nothing_and_of_a_missing_folder_is_an_error() {
    let (_temp, dir) = place();
    assert!(matches!(journal::read(&dir, at(1, 0)), Err(JournalError::Io { .. })));
    assert!(!dir.exists(), "read makes no folder");

    let journal = Journal::open(&dir).expect("open makes the folder");
    assert_eq!(read_all(&dir, journal.end()), []);
    assert_eq!(read_all(&dir, at(1, 0)), []);
    assert_eq!(snapshot(&dir), [], "read makes no file");
}

#[test]
fn e33_read_ends_before_a_torn_tail_of_the_newest_segment_and_changes_nothing() {
    let (_temp, dir) = place();
    three_records(&dir);
    let whole = record_bytes(1, 13, b"{\"type\":\"assistant\"}");
    append_to_file(&segment(&dir, 1), &whole[..whole.len() - 4]);
    let before = snapshot(&dir);

    let results: Vec<Result<Record, JournalError>> = journal::read(&dir, at(1, 0)).expect("read").collect();
    assert_eq!(results.len(), 3, "the torn tail is no record and no error");
    assert!(results.iter().all(|result| result.is_ok()));
    assert_eq!(snapshot(&dir), before);
}

#[test]
fn e33_a_payload_of_0_bytes_and_one_above_the_limit_are_refused() {
    let (_temp, dir) = place();
    let mut journal = Journal::open(&dir).expect("open");
    assert!(matches!(journal.append(Source::Agent, 1, b""), Err(JournalError::Empty)));
    let big = vec![b'x'; JOURNAL_RECORD_MAX_BYTES + 1];
    assert!(matches!(
        journal.append(Source::Agent, 1, &big),
        Err(JournalError::TooLarge { bytes }) if bytes == JOURNAL_RECORD_MAX_BYTES + 1
    ));
    drop(big);
    assert_eq!(journal.end(), at(1, 0));
    assert_eq!(snapshot(&dir), [], "nothing was written");

    // The journal still works.
    assert_eq!(journal.append(Source::Agent, 2, b"{}").expect("append"), at(1, 0));
    assert!(matches!(journal.append(Source::Sent, 3, b""), Err(JournalError::Empty)));
    assert_eq!(journal.end(), at(1, 19));
    drop(journal);
    assert_eq!(payloads(&read_all(&dir, at(1, 0))), [b"{}"]);
}

#[test]
fn e33_the_folder_is_0700_and_each_segment_is_0600() {
    let (temp, dir) = place();
    assert!(!temp.path().join("chats").exists(), "the folder above is missing too");
    let mut journal = Journal::open_with(&dir, 10).expect("open");
    let mode = |path: &Path| fs::metadata(path).expect("metadata").permissions().mode() & 0o777;
    assert_eq!(mode(&dir), 0o700);

    journal.append(Source::Agent, 1, b"first segment").expect("append");
    journal.append(Source::Agent, 2, b"second segment").expect("append");
    assert_eq!(mode(&segment(&dir, 1)), 0o600);
    assert_eq!(mode(&segment(&dir, 2)), 0o600);
    assert_eq!(mode(&dir), 0o700);
}

#[test]
fn e33_a_segment_file_with_a_wrong_name_is_corrupt() {
    for name in ["1.seg", "abcdef.seg", "0000001.seg", "00000a.seg", ".seg"] {
        let (_temp, dir) = place();
        three_records(&dir);
        fs::write(dir.join(name), b"").expect("a wrong file");
        let before = snapshot(&dir);
        assert!(
            matches!(Journal::open(&dir), Err(JournalError::Corrupt { segment: 0, offset: 0, .. })),
            "open with {name}"
        );
        assert!(
            matches!(
                journal::read(&dir, at(1, 0)),
                Err(JournalError::Corrupt { segment: 0, offset: 0, .. })
            ),
            "read with {name}"
        );
        assert_eq!(snapshot(&dir), before, "{name}: nothing changes");
    }

    // A file that is no segment is not looked at.
    let (_temp, dir) = place();
    let good = three_records(&dir);
    fs::write(dir.join("notes.txt"), b"not a segment").expect("another file");
    fs::write(dir.join("000002.seg.tmp"), b"not a segment").expect("another file");
    let journal = Journal::open(&dir).expect("open");
    assert_eq!(journal.end(), at(1, good));
    assert_eq!(read_all(&dir, at(1, 0)).len(), 3);
}

#[test]
fn e33_sync_answers_ok_and_the_records_are_there_after_a_new_open() {
    let (_temp, dir) = place();
    let mut journal = Journal::open_with(&dir, 30).expect("open");
    journal.sync().expect("a journal with no record syncs");
    journal.append(Source::Engine, 1, b"{\"pitwall\":\"prompt\"}").expect("append");
    journal.sync().expect("sync");
    journal.sync().expect("a second sync with nothing new");
    // These two start a new segment each.
    journal.append(Source::Sent, 2, b"{\"type\":\"user\"}").expect("append");
    journal.append(Source::Agent, 3, b"{\"type\":\"result\"}").expect("append");
    journal.sync().expect("sync after new segments");
    let end = journal.end();
    drop(journal);

    let journal = Journal::open_with(&dir, 30).expect("open again");
    assert_eq!(journal.end(), end);
    let all = read_all(&dir, at(1, 0));
    assert_eq!(
        all.iter()
            .map(|record| (record.source, record.ts_ms, record.at))
            .collect::<Vec<_>>(),
        [
            (Source::Engine, 1, at(1, 0)),
            (Source::Sent, 2, at(2, 0)),
            (Source::Agent, 3, at(3, 0))
        ]
    );
}

#[test]
fn e33_a_reader_sees_what_the_writer_appended_before_the_read() {
    let (_temp, dir) = place();
    let mut journal = Journal::open(&dir).expect("open");
    let first = journal.append(Source::Agent, 1, b"one").expect("append");
    let second = journal.append(Source::Agent, 2, b"two").expect("append");
    // No sync and no close: the reader reads the same files.
    assert_eq!(payloads(&read_all(&dir, first)), [b"one", b"two"]);
    assert_eq!(payloads(&read_all(&dir, second)), [b"two"]);
    let third = journal.append(Source::Agent, 3, b"three").expect("append");
    assert_eq!(payloads(&read_all(&dir, second)), [&b"two"[..], b"three"]);
    assert_eq!(third, at(1, 40));
}
