//! Acceptance tests of card E4: the byte log. CONTRACTS.md section 7.3 and
//! the head of `bytelog.rs`.

use std::path::Path;

use pitwall_term::bytelog::{ByteLog, LogError, LogLimits, LogReader};

const DAY: u64 = 86_400;
/// 11 Nov 2026, 00:00:10 UTC.
const NOW: u64 = 20_768 * DAY + 10;

fn small() -> LogLimits {
    LogLimits {
        segment_bytes: 100,
        day_limit_bytes: 1_000,
    }
}

fn pattern(from: u64, len: usize) -> Vec<u8> {
    (from..from + len as u64).map(|i| (i % 251) as u8).collect()
}

/// Reads `[from, to)` with as many calls as it takes.
fn read_range(reader: &LogReader, from: u64, to: u64) -> Result<Vec<u8>, LogError> {
    let mut out = Vec::new();
    let mut at = from;
    while at < to {
        let mut buf = vec![0u8; (to - at) as usize];
        let n = reader.read(at, &mut buf)?;
        assert!(n > 0, "read returned 0 at {at}, before the end {to}");
        out.extend_from_slice(&buf[..n]);
        at += n as u64;
    }
    Ok(out)
}

fn meta(dir: &Path) -> String {
    std::fs::read_to_string(dir.join("meta")).expect("the meta file")
}

#[test]
fn e04_a_new_log_starts_at_epoch_one_and_offset_zero() {
    let dir = tempfile::tempdir().expect("temp dir");
    let log_dir = dir.path().join("t1");
    let opened = ByteLog::open(&log_dir, small()).expect("open");
    assert!(opened.created);
    assert!(!opened.clean);
    assert_eq!(opened.log.epoch(), 1);
    assert_eq!(opened.log.end(), 0);
    assert!(meta(&log_dir).lines().any(|l| l == "epoch 1 0 new"), "meta: {:?}", meta(&log_dir));
}

#[test]
fn e04_append_returns_offsets_and_read_returns_the_bytes() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    assert_eq!(log.append(b"hello ", NOW).expect("append"), 0);
    assert_eq!(log.append(b"world", NOW).expect("append"), 6);
    assert_eq!(
        log.append(b"", NOW).expect("an empty append"),
        11,
        "an empty append returns the end and changes nothing"
    );
    assert_eq!(log.end(), 11);

    let reader = log.reader();
    assert_eq!(reader.end(), 11);
    assert_eq!(reader.epoch(), 1);
    assert_eq!(read_range(&reader, 0, 11).expect("read"), b"hello world");
    assert_eq!(read_range(&reader, 4, 9).expect("read"), b"o wor");
    let mut buf = [0u8; 8];
    assert_eq!(reader.read(11, &mut buf).expect("read at the end"), 0);
    assert_eq!(reader.read(500, &mut buf).expect("read past the end"), 0);
    assert!(reader.is_whole(0));
}

#[test]
fn e04_segments_are_plain_files_with_the_offset_as_name() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    let data = pattern(0, 250);
    for chunk in data.chunks(30) {
        log.append(chunk, NOW).expect("append");
    }
    let mut names: Vec<String> = std::fs::read_dir(dir.path())
        .expect("read dir")
        .map(|e| e.expect("entry").file_name().into_string().expect("utf-8 name"))
        .filter(|n| n.ends_with(".seg"))
        .collect();
    names.sort();
    assert_eq!(
        names,
        ["00000000000000000000.seg", "00000000000000000100.seg", "00000000000000000200.seg"]
    );
    let mut joined = Vec::new();
    for name in &names {
        joined.extend(std::fs::read(dir.path().join(name)).expect("segment"));
    }
    assert_eq!(joined, data, "the segments, one after the other, are the raw bytes");
    assert_eq!(read_range(&log.reader(), 0, 250).expect("read"), data);
}

#[test]
fn e04_a_reader_sees_each_append_and_can_be_cloned() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    let reader = log.reader();
    let other = reader.clone();
    assert_eq!(reader.end(), 0);
    log.append(&pattern(0, 150), NOW).expect("append");
    assert_eq!(reader.end(), 150);
    assert_eq!(read_range(&other, 90, 150).expect("read across two segments"), pattern(90, 60));
    let handle = std::thread::spawn(move || read_range(&other, 0, 150).expect("read on another thread"));
    assert_eq!(handle.join().expect("thread"), pattern(0, 150));
}

#[test]
fn e04_offsets_are_exact_after_reopen() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    log.append(&pattern(0, 345), NOW).expect("append");
    log.close_clean().expect("clean stop");
    assert_eq!(meta(dir.path()).lines().last(), Some("clean 345"));

    let opened = ByteLog::open(dir.path(), small()).expect("open again");
    assert!(!opened.created);
    assert!(opened.clean, "the marker was there");
    let mut log = opened.log;
    assert_eq!(log.epoch(), 1, "a clean stop keeps the epoch");
    assert_eq!(log.end(), 345);
    assert_eq!(meta(dir.path()).lines().last(), Some("open"), "open takes the marker away");
    assert_eq!(log.append(&pattern(345, 100), NOW).expect("append"), 345);
    assert_eq!(read_range(&log.reader(), 0, 445).expect("read"), pattern(0, 445));
}

#[test]
fn e04_start_without_marker_makes_new_epoch() {
    let dir = tempfile::tempdir().expect("temp dir");
    {
        let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
        log.append(&pattern(0, 130), NOW).expect("append");
        // No clean stop: the log is dropped, as in a crash.
    }
    {
        let opened = ByteLog::open(dir.path(), small()).expect("open again");
        assert!(!opened.clean);
        assert!(!opened.created);
        let mut log = opened.log;
        assert_eq!(log.epoch(), 2);
        assert_eq!(log.end(), 130, "the end is what the files hold");
        assert!(
            meta(dir.path()).lines().any(|l| l == "epoch 2 130 crash"),
            "meta: {:?}",
            meta(dir.path())
        );
        assert_eq!(log.append(b"x", NOW).expect("append"), 130, "offsets go on, they never start again");
        assert_eq!(log.reader().epoch(), 2);
        assert_eq!(read_range(&log.reader(), 0, 131).expect("the old bytes stay readable").len(), 131);
    }

    // Twice in a row.
    assert_eq!(ByteLog::open(dir.path(), small()).expect("open").log.epoch(), 3);
}

#[test]
fn e04_a_marker_that_is_not_the_real_end_does_not_count() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    log.append(&pattern(0, 50), NOW).expect("append");
    log.close_clean().expect("clean stop");
    // Bytes that reached the file after the marker: the marker lies.
    let segment = dir.path().join("00000000000000000000.seg");
    let mut bytes = std::fs::read(&segment).expect("segment");
    bytes.extend_from_slice(b"late");
    std::fs::write(&segment, bytes).expect("write");

    let opened = ByteLog::open(dir.path(), small()).expect("open");
    assert!(!opened.clean);
    assert_eq!(opened.log.epoch(), 2);
    assert_eq!(opened.log.end(), 54);
}

#[test]
fn e04_begin_epoch() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    log.append(b"abc", NOW).expect("append");
    assert_eq!(log.begin_epoch().expect("new epoch"), 2);
    assert_eq!(log.epoch(), 2);
    assert_eq!(log.reader().epoch(), 2);
    assert_eq!(log.end(), 3);
    assert!(
        meta(dir.path()).lines().any(|l| l == "epoch 2 3 new"),
        "meta: {:?}",
        meta(dir.path())
    );
    log.close_clean().expect("clean stop");
    assert_eq!(
        ByteLog::open(dir.path(), small()).expect("open").log.epoch(),
        2,
        "the epoch survives a clean stop"
    );
}

#[test]
fn e04_daily_limit_keeps_the_start_and_the_end() {
    let dir = tempfile::tempdir().expect("temp dir");
    let limits = small();
    let mut log = ByteLog::open(dir.path(), limits).expect("open").log;
    let total = 5_000usize;
    for at in (0..total).step_by(50) {
        log.append(&pattern(at as u64, 50), NOW).expect("append");
    }
    let reader = log.reader();
    assert_eq!(reader.end(), total as u64, "the end counts every byte, also the removed ones");

    // The first half of the limit is there.
    assert_eq!(read_range(&reader, 0, 500).expect("the start of the day"), pattern(0, 500));
    // The last half of the limit is there.
    assert_eq!(read_range(&reader, 4_500, 5_000).expect("the end of the day"), pattern(4_500, 500));
    // The middle is gone, and the error says where bytes start again.
    let mut buf = [0u8; 10];
    let resume_at = match reader.read(2_000, &mut buf) {
        Err(LogError::Gap { resume_at }) => resume_at,
        other => panic!("the middle of the day must be a gap, got {other:?}"),
    };
    assert!(resume_at > 2_000 && resume_at <= 4_500, "resume_at = {resume_at}");
    assert_eq!(
        read_range(&reader, resume_at, 5_000).expect("from resume_at to the end"),
        pattern(resume_at, 5_000 - resume_at as usize)
    );
    assert!(!reader.is_whole(0));
    assert!(!reader.is_whole(resume_at - 1));
    assert!(reader.is_whole(resume_at));

    // A read that starts before the gap stops in front of it.
    let before = read_range(&reader, 400, 500).expect("just before the gap");
    assert_eq!(before, pattern(400, 100));

    // At most the limit plus one segment stays on disk.
    let on_disk: u64 = std::fs::read_dir(dir.path())
        .expect("read dir")
        .map(|e| e.expect("entry"))
        .filter(|e| e.file_name().to_string_lossy().ends_with(".seg"))
        .map(|e| e.metadata().expect("metadata").len())
        .sum();
    assert!(on_disk <= limits.day_limit_bytes + limits.segment_bytes, "{on_disk} bytes on disk");
    assert!(
        on_disk >= limits.day_limit_bytes - limits.segment_bytes,
        "too much was removed: {on_disk} bytes on disk"
    );
}

#[test]
fn e04_the_gap_survives_a_reopen() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    for at in (0..3_000).step_by(100) {
        log.append(&pattern(at, 100), NOW).expect("append");
    }
    let mut buf = [0u8; 10];
    let before = match log.reader().read(1_000, &mut buf) {
        Err(LogError::Gap { resume_at }) => resume_at,
        other => panic!("expected a gap, got {other:?}"),
    };
    log.close_clean().expect("clean stop");

    let log = ByteLog::open(dir.path(), small()).expect("open again").log;
    let reader = log.reader();
    assert_eq!(reader.end(), 3_000);
    match reader.read(1_000, &mut buf) {
        Err(LogError::Gap { resume_at }) => assert_eq!(resume_at, before),
        other => panic!("the gap is gone after a reopen: {other:?}"),
    }
    assert_eq!(read_range(&reader, 0, 500).expect("the start"), pattern(0, 500));
    assert!(!reader.is_whole(0));
}

#[test]
fn e04_a_new_day_has_a_new_budget() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    for at in (0..900).step_by(100) {
        log.append(&pattern(at, 100), NOW).expect("day one, under the limit");
    }
    for at in (900..1_800).step_by(100) {
        log.append(&pattern(at, 100), NOW + DAY).expect("day two, under the limit");
    }
    let reader = log.reader();
    assert!(reader.is_whole(0), "1,800 bytes in two days of 900 bytes each: nothing is removed");
    assert_eq!(read_range(&reader, 0, 1_800).expect("read"), pattern(0, 1_800));
}

#[test]
fn e04_a_damaged_meta_file_is_an_error() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    log.append(b"abc", NOW).expect("append");
    log.close_clean().expect("clean stop");
    std::fs::write(dir.path().join("meta"), "epoch one zero\n").expect("write");
    assert!(
        matches!(ByteLog::open(dir.path(), small()), Err(LogError::Corrupt(_))),
        "a meta file that does not parse must not be replaced"
    );
}

#[test]
fn e04_default_limits_are_the_contract() {
    let limits = LogLimits::default();
    assert_eq!(limits.segment_bytes, 8 * 1024 * 1024);
    assert_eq!(limits.day_limit_bytes, 256 * 1024 * 1024);
}

#[test]
fn e04_a_last_line_that_a_crash_cut_off_is_removed() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    log.append(&pattern(0, 50), NOW).expect("append");
    log.close_clean().expect("clean stop");

    // A crash in the middle of a write: the last line has no line end.
    let path = dir.path().join("meta");
    let mut text = std::fs::read_to_string(&path).expect("meta");
    text.push_str("gap 12");
    std::fs::write(&path, &text).expect("write");

    let opened = ByteLog::open(dir.path(), small()).expect("a cut last line is not damage");
    let mut log = opened.log;
    assert_eq!(log.end(), 50);
    assert!(log.reader().is_whole(0), "the cut line is not a gap");
    log.append(b"more", NOW).expect("append");
    let text = meta(dir.path());
    assert!(
        !text.contains("gap 12"),
        "the cut line is removed, so that the next record is not glued to it: {text:?}"
    );
    assert!(text.lines().all(|line| !line.is_empty()), "meta: {text:?}");
    // The log still opens after that.
    log.close_clean().expect("clean stop");
    ByteLog::open(dir.path(), small()).expect("open again");
}

#[test]
fn e04_append_goes_on_after_a_reopen_past_the_daily_limit() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut log = ByteLog::open(dir.path(), small()).expect("open").log;
    for at in (0..3_000).step_by(100) {
        log.append(&pattern(at, 100), NOW).expect("append");
    }
    log.close_clean().expect("clean stop");

    let mut log = ByteLog::open(dir.path(), small()).expect("open again").log;
    for at in (3_000..5_000).step_by(100) {
        log.append(&pattern(at, 100), NOW).expect("append on the same day");
    }
    let reader = log.reader();
    assert_eq!(reader.end(), 5_000);
    assert_eq!(
        read_range(&reader, 0, 500).expect("the start of the day is still there"),
        pattern(0, 500)
    );
    assert_eq!(read_range(&reader, 4_500, 5_000).expect("the end of the day"), pattern(4_500, 500));
    let mut buf = [0u8; 10];
    assert!(
        matches!(reader.read(2_500, &mut buf), Err(LogError::Gap { .. })),
        "the gap grew over the reopen"
    );
    let on_disk: u64 = std::fs::read_dir(dir.path())
        .expect("read dir")
        .map(|e| e.expect("entry"))
        .filter(|e| e.file_name().to_string_lossy().ends_with(".seg"))
        .map(|e| e.metadata().expect("metadata").len())
        .sum();
    assert!(
        on_disk <= 1_100,
        "{on_disk} bytes on disk: the limit of the day counts the bytes from before the reopen"
    );
}
