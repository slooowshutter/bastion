//! Card E1204: the logs through a real engine (CONTRACTS-12.md 10.1 to
//! 10.4): the list, clear and delete, the level and the retention, the read,
//! and the retention at the engine's start.

mod common;
mod support;

use std::path::Path;
use std::time::Instant;

use pitwall_core::limits::{DEBUG_FILES_KEPT, DEBUG_KEEP_DAYS, ENGINE_LOG_KEEP_MB};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use support::{P4World, PATIENCE, app, cli};

fn files_of(outcome: Result<Outcome, pb::Error>) -> pb::LogFiles {
    match outcome {
        Ok(Outcome::LogFiles(files)) => files,
        other => panic!("log files: {other:?}"),
    }
}

async fn list(w: &P4World) -> pb::LogFiles {
    files_of(w.run(Body::ListLogFiles(pb::ListLogFiles {})).await)
}

fn action(id: &str, clear: bool) -> Body {
    Body::LogFileAction(pb::LogFileAction { id: id.to_string(), clear })
}

fn settings(level: Option<&str>, retention: &[(&str, u32, u32)]) -> Body {
    Body::SetLogSettings(pb::SetLogSettings {
        level: level.map(str::to_string),
        retention: retention
            .iter()
            .map(|(kind, keep_days, keep_mb)| pb::LogRetention {
                kind: kind.to_string(),
                keep_days: *keep_days,
                keep_mb: *keep_mb,
            })
            .collect(),
    })
}

fn read(id: &str, offset: u64) -> Body {
    Body::ReadLogFile(pb::ReadLogFile {
        id: id.to_string(),
        offset,
    })
}

fn write(path: &Path, text: &str) {
    std::fs::create_dir_all(path.parent().expect("a folder")).expect("folder");
    std::fs::write(path, text).expect("write");
}

#[tokio::test(flavor = "multi_thread")]
async fn e1204_the_logs_are_the_apps_only() {
    let w = P4World::new().await;
    for body in [
        Body::ListLogFiles(pb::ListLogFiles {}),
        action("engine_log:state/pitwalld.log", true),
        settings(Some("debug"), &[]),
        read("engine_log:state/pitwalld.log", 0),
    ] {
        let error = w.refused(&cli(), body).await;
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, "Use the app.")
        );
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1204_the_list_has_every_entry_its_total_the_level_and_the_retention() {
    let w = P4World::new().await;
    let paths = w.paths();
    write(&paths.log_file(), "one line\n");
    write(&paths.state().join("pitwalld.err.log"), "a panic\n");
    write(&paths.chat("c1").join("claude-1.txt"), "debug\n");
    write(&paths.chat("c1").join("000001.seg"), "journal");
    let files = list(&w).await;
    let kinds: Vec<&str> = files.files.iter().map(|file| file.kind.as_str()).collect();
    assert_eq!(kinds, ["engine_log", "engine_err", "claude_debug", "chat_journal", "database"]);
    assert_eq!(files.total_bytes, files.files.iter().map(|file| file.size).sum::<u64>());
    assert!(files.disk_free_bytes > 0);
    assert_eq!(files.level, "info");
    let retention: Vec<(&str, u32, u32)> = files.retention.iter().map(|r| (r.kind.as_str(), r.keep_days, r.keep_mb)).collect();
    let mb = ENGINE_LOG_KEEP_MB;
    assert_eq!(
        retention,
        [
            ("engine_log", 0, mb),
            ("engine_err", 0, mb),
            ("engine_out", 0, mb),
            ("keeper_log", 0, mb),
            ("claude_debug", DEBUG_KEEP_DAYS, 0),
        ]
    );
    let debug = &files.files[2];
    assert_eq!(debug.id, "claude_debug:state/chats/c1/claude-1.txt");
    assert_eq!(debug.path, paths.chat("c1").join("claude-1.txt").to_string_lossy());
    assert_eq!((debug.chat_id.as_str(), debug.files, debug.writing), ("c1", 1, true));
}

#[tokio::test(flavor = "multi_thread")]
async fn e1204_only_the_logs_are_cleared_and_only_debug_files_deleted() {
    let w = P4World::new().await;
    let paths = w.paths();
    write(&paths.log_file(), "old lines\n");
    write(&paths.chat("c1").join("claude-1.txt"), "debug 1\n");
    write(&paths.chat("c1").join("claude-2.txt"), "debug 2\n");
    write(&paths.chat("c1").join("000001.seg"), "the chat");
    write(&paths.terminal("t1").join("meta"), "the terminal");
    let db_before = std::fs::metadata(paths.store()).expect("the database").len();

    for (id, clear) in [
        ("chat_journal:state/chats/c1", false),
        ("chat_journal:state/chats/c1", true),
        ("terminal_log:state/terminals/t1", false),
        ("terminal_log:state/terminals/t1", true),
        ("database:state/pitwall.db", false),
        ("database:state/pitwall.db", true),
        ("engine_log:state/pitwalld.log", false),
        ("claude_debug:state/chats/c1/claude-2.txt", true),
    ] {
        let error = w.refused(&app(), action(id, clear)).await;
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{id} {clear}: {error:?}");
    }
    for id in [
        "chat_journal:state/chats/../..",
        "engine_log:../pitwalld.log",
        "claude_debug:state/chats/c1/../../x",
    ] {
        let error = w.refused(&app(), action(id, false)).await;
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{id}");
    }
    assert_eq!(
        std::fs::read_to_string(paths.chat("c1").join("000001.seg")).expect("journal"),
        "the chat"
    );
    assert_eq!(
        std::fs::read_to_string(paths.terminal("t1").join("meta")).expect("terminal"),
        "the terminal"
    );
    assert!(std::fs::metadata(paths.store()).expect("the database").len() >= db_before);

    let files = files_of(w.run(action("engine_log:state/pitwalld.log", true)).await);
    assert_eq!(std::fs::metadata(paths.log_file()).expect("still there").len(), 0);
    let log = files.files.iter().find(|file| file.kind == "engine_log").expect("listed");
    assert_eq!(log.size, 0);

    let files = files_of(w.run(action("claude_debug:state/chats/c1/claude-2.txt", false)).await);
    assert!(files.files.iter().all(|file| file.kind != "claude_debug"));
    assert!(!paths.chat("c1").join("claude-1.txt").exists());
    assert!(paths.chat("c1").join("000001.seg").exists());
    let error = w.refused(&app(), action("claude_debug:state/chats/c1/claude-2.txt", false)).await;
    assert_eq!(error.code, ErrorCode::NotFound as i32);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1204_the_settings_are_checked_whole_then_kept() {
    let w = P4World::new().await;
    for body in [
        settings(Some("verbose"), &[]),
        settings(Some("debug"), &[("database", 0, 10)]),
        settings(None, &[("engine_log", 3, 10)]),
        settings(None, &[("claude_debug", 3, 10)]),
        settings(None, &[("chat_journal", 0, 0)]),
        settings(None, &[("nothing", 0, 1)]),
    ] {
        let error = w.refused(&app(), body).await;
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    }
    // Nothing of a refused call was kept.
    let files = list(&w).await;
    assert_eq!(files.level, "info");
    assert!(
        files
            .retention
            .iter()
            .any(|r| r.kind == "engine_log" && r.keep_mb == ENGINE_LOG_KEEP_MB)
    );

    let files = files_of(
        w.run(settings(Some("debug"), &[("keeper_log", 0, 0), ("claude_debug", 30, 0)]))
            .await,
    );
    assert_eq!(files.level, "debug");
    let keeper = files.retention.iter().find(|r| r.kind == "keeper_log").expect("keeper");
    assert_eq!((keeper.keep_days, keeper.keep_mb), (0, 0));
    let debug = files.retention.iter().find(|r| r.kind == "claude_debug").expect("debug");
    assert_eq!((debug.keep_days, debug.keep_mb), (30, 0));
    let engine = files.retention.iter().find(|r| r.kind == "engine_log").expect("engine");
    assert_eq!(engine.keep_mb, ENGINE_LOG_KEEP_MB);
    let stored = w.stored(|s| s.log_settings());
    assert_eq!(stored.get("level").map(String::as_str), Some("debug"));
    assert_eq!(stored.get("keep_mb.keeper_log").map(String::as_str), Some("0"));
    assert_eq!(stored.get("keep_days.claude_debug").map(String::as_str), Some("30"));
}

#[tokio::test(flavor = "multi_thread")]
async fn e1204_a_debug_file_is_read_redacted_and_a_log_as_it_is() {
    let w = P4World::new().await;
    let paths = w.paths();
    let plain = "2026-11-22T18:43:07.770Z [DEBUG] MCP server \"n\": Successfully connected in 412ms\n";
    write(
        &paths.chat("c1").join("claude-1.txt"),
        &format!(
            "{plain}2026-11-22T18:43:07.773Z [DEBUG] MCP server \"n\": HTTP transport options: {{\"url\":\"https://x\",\"headers\":{{\"Authorization\":\"Bearer sk-1\"}}}}\n"
        ),
    );
    write(&paths.log_file(), "0123456789");
    let chunk = match w.run(read("claude_debug:state/chats/c1/claude-1.txt", 0)).await {
        Ok(Outcome::LogChunk(chunk)) => chunk,
        other => panic!("a chunk: {other:?}"),
    };
    let (offset, size) = (chunk.offset, chunk.size);
    let text = String::from_utf8(chunk.data).expect("text");
    // A line with a word of 10.2 keeps its time and level only; another line as it is.
    assert_eq!(text, format!("{plain}2026-11-22T18:43:07.773Z [DEBUG] [redacted]\n"));
    assert!(!text.contains("sk-1"));
    // The offsets and the size of a debug file count its redacted text: the app reads on from the offset plus what came.
    assert_eq!((offset, size), (0, text.len() as u64));
    let next = plain.len() as u64;
    let chunk = match w.run(read("claude_debug:state/chats/c1/claude-1.txt", next)).await {
        Ok(Outcome::LogChunk(chunk)) => chunk,
        other => panic!("a chunk: {other:?}"),
    };
    assert_eq!((chunk.offset, chunk.data.as_slice()), (next, &text.as_bytes()[plain.len()..]));
    let chunk = match w.run(read("engine_log:state/pitwalld.log", 3)).await {
        Ok(Outcome::LogChunk(chunk)) => chunk,
        other => panic!("a chunk: {other:?}"),
    };
    assert_eq!((chunk.offset, chunk.data.as_slice(), chunk.size), (3, b"3456789".as_slice(), 10));
    assert_eq!(chunk.id, "engine_log:state/pitwalld.log");
    for (id, code) in [
        ("chat_journal:state/chats/c1", ErrorCode::FailedPrecondition),
        ("keeper_log:state/keeper.log", ErrorCode::NotFound),
        ("claude_debug:state/chats/c1/../../pitwalld.log", ErrorCode::InvalidArgument),
    ] {
        assert_eq!(w.refused(&app(), read(id, 0)).await.code, code as i32, "{id}");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1204_the_retention_runs_at_the_engines_start() {
    let mut w = P4World::new().await;
    let paths = w.paths();
    files_of(w.run(settings(None, &[("engine_log", 0, 1), ("engine_out", 0, 0)])).await);
    let line = "2026-11-22T18:43:07.773Z  INFO pitwall: a line of the engine log\n";
    let big = line.repeat(2 * 1024 * 1024 / line.len() + 1);
    write(&paths.log_file(), &big);
    write(&paths.state().join("pitwalld.out.log"), &big);
    for n in 1..=5 {
        write(&paths.chat("c1").join(format!("claude-{n}.txt")), "debug\n");
    }
    w.restart().await;
    let limit = 1024 * 1024;
    let start = Instant::now();
    while std::fs::metadata(paths.log_file()).expect("the log").len() > limit {
        assert!(start.elapsed() < PATIENCE, "the log was not cut at the start");
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    let kept = std::fs::read_to_string(paths.log_file()).expect("the log");
    assert!(kept.len() as u64 > limit / 2 && big.ends_with(&kept) && kept.starts_with("2026-"));
    // No limit: as it was.
    assert_eq!(std::fs::read_to_string(paths.state().join("pitwalld.out.log")).expect("out"), big);
    while (1..=5)
        .filter(|n| paths.chat("c1").join(format!("claude-{n}.txt")).exists())
        .count()
        > DEBUG_FILES_KEPT
    {
        assert!(start.elapsed() < PATIENCE, "the old debug files stayed");
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert!(paths.chat("c1").join("claude-5.txt").exists() && !paths.chat("c1").join("claude-2.txt").exists());
}
