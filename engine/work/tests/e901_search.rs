//! Acceptance tests of card E901: `search_files` (CONTRACTS-9.md), with the
//! real `git`, on repositories in a temp folder.
//!
//! Most tests call `search.rs` with a repository as the folder of a
//! workspace: `.context/` is in its exclude file, as the engine writes it.
//! The last tests go through a whole engine, and through a connection of
//! each protocol version.

mod common;

use std::path::{Path, PathBuf};
use std::time::Duration;

use bastion_core::limits::{
    FILE_LIST_PAGE, FILE_READ_MAX_BYTES, MAX_MESSAGE_FRAME, SEARCH_LINE_MAX_BYTES, SEARCH_LINES_MAX, SEARCH_QUERY_MAX_BYTES,
    SEARCH_RESULT_BYTES,
};
use bastion_core::{EngineError, Paths};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{ErrorCode, WorkspaceState};
use bastion_store::ProjectRow;
use bastion_term::registry::Upper;
use bastion_work::search::search_files;
use bastion_work::tools::Tools;
use common::engine_world::EngineWorld;
use common::{git, git_env, repo, write};
use prost::Message;

/// A folder of a workspace: a repository on `main` with `README.md`, the
/// ignore rule `*.log`, and `.context/` in its exclude file.
struct World {
    _dir: tempfile::TempDir,
    tools: Tools,
    ws: PathBuf,
    project: ProjectRow,
}

fn project_row(main: &Path, kind: pb::ProjectKind) -> ProjectRow {
    ProjectRow {
        project_id: "22222222-2222-4222-8222-222222222222".into(),
        name: "app".into(),
        organization_id: "00000000-0000-4000-8000-000000000001".into(),
        kind,
        origin_url: String::new(),
        main_path: main.to_str().expect("utf-8").into(),
        settings: pb::ProjectSettings {
            base_branch: "main".into(),
            copy_list: Vec::new(),
            shared_folders: Vec::new(),
            setup_command: String::new(),
            rebuildable: vec!["dist".into()],
        },
        branch_prefix: String::new(),
        created_ms: 1,
        chief: false,
    }
}

impl World {
    fn new() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let ws = top.join("w");
        repo(&ws);
        write(&ws.join(".gitignore"), "*.log\n");
        git(&ws, &["add", ".gitignore"]);
        git(&ws, &["commit", "-q", "-m", "ignore"]);
        write(&ws.join(".git/info/exclude"), ".context/\n");
        World {
            tools: common::tools(&top, "exit 1"),
            project: project_row(&ws, pb::ProjectKind::Git),
            _dir: dir,
            ws,
        }
    }

    /// A plain folder, as a project of kind `FOLDER`. No git can run: its
    /// program does not exist.
    fn folder() -> World {
        let mut world = World::new();
        std::fs::remove_dir_all(world.ws.join(".git")).expect("no git");
        world.project = project_row(&world.ws, pb::ProjectKind::Folder);
        world.tools.git = PathBuf::from("/nonexistent/git");
        world
    }

    async fn search(&self, query: &str) -> Result<pb::SearchResults, EngineError> {
        search_files(&self.tools, &self.ws, &self.project, &git_env(), query).await
    }

    async fn found(&self, query: &str) -> pb::SearchResults {
        let results = self.search(query).await.expect("a search");
        assert!(results.complete, "{results:?}");
        results
    }

    /// Commits every file of the folder.
    fn commit(&self) {
        git(&self.ws, &["add", "-A"]);
        git(&self.ws, &["commit", "-q", "-m", "files"]);
    }
}

fn paths(results: &pb::SearchResults) -> Vec<&str> {
    results.files.iter().map(|file| file.path.as_str()).collect()
}

/// Each line of the result: its path, its number and its text.
fn lines(results: &pb::SearchResults) -> Vec<(String, u32, String)> {
    results
        .files
        .iter()
        .flat_map(|file| file.lines.iter().map(|line| (file.path.clone(), line.line, line.text.clone())))
        .collect()
}

fn ranges(line: &pb::SearchLine) -> Vec<(u32, u32)> {
    line.ranges.iter().map(|range| (range.start, range.end)).collect()
}

/// The one line of the one file of a result.
fn only_line(results: &pb::SearchResults) -> &pb::SearchLine {
    assert_eq!(results.files.len(), 1, "{results:?}");
    assert_eq!(results.files[0].lines.len(), 1, "{results:?}");
    &results.files[0].lines[0]
}

fn counts(results: &pb::SearchResults) -> (u32, u32, u32) {
    (results.match_count, results.line_count, results.file_count)
}

fn code_of<T: std::fmt::Debug>(result: Result<T, EngineError>) -> ErrorCode {
    result.expect_err("an error").code
}

// ------------------------------------------------------- 2.1 which files

#[tokio::test(flavor = "multi_thread")]
async fn e901_tracked_and_untracked_files_are_searched_and_ignored_ones_are_not() {
    let w = World::new();
    write(&w.ws.join("src/main.rs"), "fn main() {\n    let needle = 1;\n}\n");
    w.commit();
    write(&w.ws.join("notes.txt"), "a Needle here\n");
    write(&w.ws.join("debug.log"), "needle in an ignored file\n");
    write(&w.ws.join(".context/plan.md"), "needle of an agent\n");
    std::fs::write(w.ws.join("blob.bin"), b"\x00needle\n").expect("a binary file");
    let nested = w.ws.join("nested");
    repo(&nested);
    write(&nested.join("inner.txt"), "needle in a repository of its own\n");

    let results = w.found("needle").await;
    assert_eq!(paths(&results), ["notes.txt", "src/main.rs"]);
    assert_eq!(
        lines(&results),
        [
            ("notes.txt".into(), 1, "a Needle here".into()),
            ("src/main.rs".into(), 2, "    let needle = 1;".into())
        ]
    );
    assert_eq!(counts(&results), (2, 2, 2));
    // A text that no file holds.
    let none = w.found("nowhere at all").await;
    assert_eq!(
        none,
        pb::SearchResults {
            complete: true,
            ..Default::default()
        }
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_the_files_come_in_the_byte_order_of_their_paths_and_the_lines_in_order() {
    let w = World::new();
    for path in ["a/x", "a.txt", "a-b", "_", "B", "é.txt"] {
        write(&w.ws.join(path), "zero\nkey one\nkey two\n");
    }
    git(&w.ws, &["add", "a/x", "_"]);
    let results = w.found("KEY").await;
    assert_eq!(paths(&results), ["B", "_", "a-b", "a.txt", "a/x", "é.txt"]);
    for file in &results.files {
        let numbers: Vec<u32> = file.lines.iter().map(|line| line.line).collect();
        assert_eq!(numbers, [2, 3], "{}", file.path);
    }
    assert_eq!(counts(&results), (12, 12, 6));
}

// ------------------------------------------------------ 1.1.5 the matches

#[tokio::test(flavor = "multi_thread")]
async fn e901_no_regard_to_case_and_the_ranges_are_bytes_of_the_text() {
    let w = World::new();
    write(&w.ws.join("a.txt"), "Foo and FOO and fOo\n");
    write(&w.ws.join("b.txt"), "é ß 🙂 foo\n");
    let both = w.found("foo").await;
    assert_eq!(paths(&both), ["a.txt", "b.txt"]);
    assert_eq!(ranges(&both.files[0].lines[0]), [(0, 3), (8, 11), (16, 19)]);
    // é and ß are two bytes each, the emoji four.
    assert_eq!(ranges(&both.files[1].lines[0]), [(11, 14)]);
    assert_eq!(counts(&both), (4, 2, 2));

    // Two matches on one line never overlap.
    write(&w.ws.join("c.txt"), "aaaaa\n");
    let found = w.found("AA").await;
    assert_eq!(ranges(only_line(&found)), [(0, 2), (2, 4)]);
    assert_eq!(counts(&found), (2, 1, 1));
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_a_dotted_capital_i_matches_only_itself() {
    let w = World::new();
    write(&w.ws.join("dotted.txt"), "İx and ix\n");
    write(&w.ws.join("plain.txt"), "only ix here\n");
    let dotted = w.found("İx").await;
    assert_eq!(paths(&dotted), ["dotted.txt"]);
    assert_eq!(ranges(only_line(&dotted)), [(0, 3)]);
    assert_eq!(counts(&dotted), (1, 1, 1));
    let plain = w.found("ix").await;
    assert_eq!(ranges(&plain.files[0].lines[0]), [(8, 10)], "the ix of dotted.txt");
    assert_eq!(paths(&plain), ["dotted.txt", "plain.txt"]);
    assert_eq!(counts(&plain), (2, 2, 2));
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_a_repository_that_sets_grep_column_gives_the_same_lines_and_ranges() {
    let w = World::new();
    write(&w.ws.join("a.txt"), "xx Foo and foo\n");
    write(&w.ws.join("src/b.rs"), "// the FOO\nnone\nfoo\n");
    let without = w.found("foo").await;
    // An agent can write the config of the repository. With it, git puts a
    // column field before each text.
    git(&w.ws, &["config", "grep.column", "true"]);
    let said = git(&w.ws, &["grep", "--untracked", "-n", "-z", "-e", "Foo", "--", "a.txt"]);
    assert!(said.starts_with("a.txt\x001\x004\x00"), "{said:?}");
    let with = w.found("foo").await;
    assert_eq!(with, without);
    assert_eq!(
        lines(&with),
        [
            ("a.txt".into(), 1, "xx Foo and foo".into()),
            ("src/b.rs".into(), 1, "// the FOO".into()),
            ("src/b.rs".into(), 3, "foo".into())
        ]
    );
    assert_eq!(ranges(&with.files[0].lines[0]), [(3, 6), (11, 14)]);
    assert_eq!(ranges(&with.files[1].lines[0]), [(7, 10)]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_a_query_that_starts_with_a_dash_stays_a_text() {
    let w = World::new();
    write(&w.ws.join("a.txt"), "run it with --version\n-e is a flag\n");
    let found = w.found("--version").await;
    assert_eq!(ranges(only_line(&found)), [(12, 21)]);
    let found = w.found("-e is").await;
    assert_eq!(lines(&found), [("a.txt".into(), 2, "-e is a flag".into())]);
}

// -------------------------------------------------------- 1.1.3 the limits

#[tokio::test(flavor = "multi_thread")]
async fn e901_a_long_line_is_cut_at_a_character_boundary_and_a_match_after_the_cut_is_counted() {
    let w = World::new();
    // `é` takes the bytes 999 and 1000: the cut at 1,000 would split it.
    let line = format!("needle{}é NEEDLE tail", "-".repeat(993));
    assert_eq!(line.find('é'), Some(SEARCH_LINE_MAX_BYTES - 1));
    write(&w.ws.join("min.js"), &format!("{line}\nshort needle\n"));
    let results = w.found("needle").await;
    let long = &results.files[0].lines[0];
    assert_eq!(long.text, line[..SEARCH_LINE_MAX_BYTES - 1]);
    assert!(long.cut);
    assert_eq!(ranges(long), [(0, 6)], "the match after the cut is not in the ranges");
    let short = &results.files[0].lines[1];
    assert!(!short.cut);
    assert_eq!(ranges(short), [(6, 12)]);
    assert_eq!(counts(&results), (3, 2, 1), "it is counted");
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_more_than_500_matching_lines_give_the_first_500_and_the_counts_of_all() {
    let w = World::new();
    let file = |count: usize| (1..=count).map(|n| format!("skip {n}\nmatch {n}\n")).collect::<String>();
    write(&w.ws.join("a.txt"), &file(300));
    write(&w.ws.join("b/c.txt"), &file(300));
    write(&w.ws.join("b.txt"), &file(10));
    w.commit();
    let results = w.found("MATCH").await;
    assert_eq!(paths(&results), ["a.txt", "b.txt", "b/c.txt"]);
    let given: Vec<usize> = results.files.iter().map(|file| file.lines.len()).collect();
    assert_eq!(given, [300, 10, 190]);
    assert_eq!(given.iter().sum::<usize>(), SEARCH_LINES_MAX);
    let last = results.files[2].lines.last().expect("a line");
    assert_eq!((last.line, last.text.as_str()), (380, "match 190"));
    assert_eq!(counts(&results), (610, 610, 3), "the counts of all");
    assert!(results.complete);
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_the_byte_budget_stops_the_list_before_500_lines_and_the_answer_fits_in_a_frame() {
    let w = World::new();
    // 500 matches on each line: about 4.5 KB of each encoded line.
    let line = "ab".repeat(SEARCH_LINE_MAX_BYTES / 2);
    write(&w.ws.join("a.txt"), &format!("{line}\n").repeat(300));
    let results = w.found("ab").await;
    let given = results.files[0].lines.len();
    assert!((1..SEARCH_LINES_MAX).contains(&given), "{given} lines");
    assert_eq!(results.files[0].lines[0].ranges.len(), SEARCH_LINE_MAX_BYTES / 2);
    assert_eq!(counts(&results), (300 * 500, 300, 1));
    let files = pb::SearchResults {
        files: results.files.clone(),
        ..Default::default()
    };
    assert!(files.encoded_len() <= SEARCH_RESULT_BYTES, "{}", files.encoded_len());
    let one_more = files.files[0].lines[0].encoded_len() + 3;
    assert!(
        files.encoded_len() + one_more > SEARCH_RESULT_BYTES,
        "one more line would pass the budget"
    );
    let message = pb::HostMessage {
        body: Some(pb::host_message::Body::CommandResult(pb::CommandResult {
            command_id: new_id(),
            result: Some(Outcome::SearchResults(results)),
        })),
    };
    let frame = bastion_protocol::message::encode_host(&message).expect("it fits in a frame");
    assert!(frame.len() <= MAX_MESSAGE_FRAME);
}

// ---------------------------------------------------------- 1.1.1 the query

#[tokio::test(flavor = "multi_thread")]
async fn e901_a_query_of_one_character_runs_nothing_and_a_bad_one_is_refused() {
    let mut w = World::new();
    write(&w.ws.join("a.txt"), "a é b\n");
    // No git can run: a search that ran would fail.
    w.tools.git = PathBuf::from("/nonexistent/git");
    for query in ["", "a", "  a  ", "é", " \u{a0}é"] {
        let results = w.search(query).await.expect("an empty result");
        assert_eq!(
            results,
            pb::SearchResults {
                complete: true,
                ..Default::default()
            },
            "{query:?}"
        );
    }
    for query in ["a\nb", "a\rb", "a\0b", "a\tb", "\u{1b}[0m", "ab\n"] {
        assert_eq!(code_of(w.search(query).await), ErrorCode::InvalidArgument, "{query:?}");
    }
    let long = "a".repeat(SEARCH_QUERY_MAX_BYTES + 1);
    assert_eq!(code_of(w.search(&long).await), ErrorCode::InvalidArgument);
    // At the limit, it runs.
    let at_limit = "a".repeat(SEARCH_QUERY_MAX_BYTES);
    assert_eq!(code_of(w.search(&at_limit).await), ErrorCode::ToolFailed);
}

// ------------------------------------------------------- 2.2 a plain folder

#[tokio::test(flavor = "multi_thread")]
async fn e901_a_folder_project_is_searched_by_the_walk() {
    let w = World::folder();
    write(&w.ws.join("src/a.txt"), "one Needle\nSTRAẞE\r\n");
    write(&w.ws.join("node_modules/x.js"), "needle\n");
    write(&w.ws.join("dist/y.js"), "needle\n");
    write(&w.ws.join("src/dist/z.txt"), "needle\n");
    write(&w.ws.join(".git/config"), "needle\n");
    write(&w.ws.join("big.txt"), &"needle\n".repeat(FILE_READ_MAX_BYTES as usize / 7 + 1));
    std::fs::write(w.ws.join("blob.bin"), b"needle\x00\n").expect("a binary file");
    std::os::unix::fs::symlink(w.ws.join("src/a.txt"), w.ws.join("link.txt")).expect("a link");
    let outside = w.ws.parent().expect("a parent").join("outside.txt");
    write(&outside, "needle\n");
    std::os::unix::fs::symlink(&outside, w.ws.join("out.txt")).expect("a link");
    std::os::unix::fs::symlink(w.ws.join("src"), w.ws.join("src-link")).expect("a link");

    let results = w.found("needle").await;
    assert_eq!(lines(&results), [("src/a.txt".into(), 1, "one Needle".into())]);
    assert_eq!(counts(&results), (1, 1, 1));
    // The rule of 1.1.5 is the engine's own here: `ẞ` lowercases to `ß`,
    // and the line end `\r\n` is not in the text.
    let sharp = w.found("straße").await;
    assert_eq!(
        (only_line(&sharp).text.as_str(), ranges(only_line(&sharp))),
        ("STRAẞE", vec![(0, 8)])
    );
    write(&w.ws.join("src/i.txt"), "İx ix\n");
    let dotted = w.found("İX").await;
    assert_eq!(ranges(&dotted.files[0].lines[0]), [(0, 3)]);
    assert_eq!(counts(&dotted), (1, 1, 1));
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_a_folder_is_walked_once_beyond_a_page_and_in_the_byte_order_of_its_paths() {
    let w = World::folder();
    // The walk enters the folder `a` before it sees `a-b`: the paths are
    // sorted after it.
    for path in ["a/x", "a.txt", "a-b"] {
        write(&w.ws.join(path), "key\n");
    }
    // More files than one page of `list_files`: the last one is found too.
    let many = FILE_LIST_PAGE + 100;
    for n in 0..many {
        write(
            &w.ws.join(format!("many/{n:05}.txt")),
            if n == many - 1 { "the key\n" } else { "-\n" },
        );
    }
    let results = w.found("KEY").await;
    let last = format!("many/{:05}.txt", many - 1);
    assert_eq!(paths(&results), ["a-b", "a.txt", "a/x", last.as_str()]);
    assert_eq!(counts(&results), (4, 4, 4));
}

// -------------------------------------------------------- through the engine

fn search_body(workspace_id: &str, query: &str) -> Body {
    Body::SearchFiles(pb::SearchFiles {
        workspace_id: workspace_id.into(),
        query: query.into(),
    })
}

fn results_of(outcome: Result<Outcome, pb::Error>) -> pb::SearchResults {
    match outcome {
        Ok(Outcome::SearchResults(results)) => results,
        other => panic!("not search_results: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_the_engine_searches_a_ready_workspace_and_refuses_one_that_is_not() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let folder = w.folder(id);
    write(&folder.join("src/lib.rs"), "// the needle\n");
    write(&folder.join(".context/notes.md"), "needle of an agent\n");

    let results = results_of(w.run(search_body(id, "needle")).await);
    assert_eq!(lines(&results), [("src/lib.rs".into(), 1, "// the needle".into())]);
    // Not stored: the same command ID again sees the file of now.
    let command_id = new_id();
    let first = results_of(w.run_with(&command_id, search_body(id, "NEEDLE")).await);
    assert_eq!(first.line_count, 1);
    write(&folder.join("src/more.rs"), "needle\n");
    let again = results_of(w.run_with(&command_id, search_body(id, "NEEDLE")).await);
    assert_eq!(again.line_count, 2);
    // Beside the later commands of its connection.
    let command = pb::Command {
        command_id: new_id(),
        body: Some(search_body(id, "needle")),
    };
    assert!(Upper::beside(&w.engine, &command));
    assert_eq!(w.tmp_files(), [""; 0]);

    for state in [
        WorkspaceState::Archiving,
        WorkspaceState::Archived,
        WorkspaceState::Restoring,
        WorkspaceState::Failed,
    ] {
        w.set_state(id, state);
        let error = w.run(search_body(id, "needle")).await.expect_err("refused");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{state:?}");
    }
    let error = w.run(search_body(&new_id(), "needle")).await.expect_err("no such workspace");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_the_engine_searches_a_plain_folder() {
    let w = EngineWorld::new("exit 1").await;
    let folder = w.top.join("home/Code/notes");
    write(&folder.join("todo.md"), "- one\n- TWO\n");
    write(&folder.join("target/out.md"), "- two\n");
    let project = w.open(&folder).await;
    assert_eq!(project.kind, pb::ProjectKind::Folder as i32);
    let workspace = w.only_workspace(&project.project_id);
    let results = results_of(w.run(search_body(&workspace.workspace_id, "two")).await);
    assert_eq!(lines(&results), [("todo.md".into(), 2, "- TWO".into())]);
    let error = w.run(search_body(&workspace.workspace_id, "a\nb")).await.expect_err("refused");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    w.registry.shutdown().await;
}

// ----------------------------------------------------- 3 protocol 2 only

/// A connection to the engine of `w` on its local socket, with a `hello` of
/// `protocol`. Gives the result of `body`.
async fn over_protocol(w: &EngineWorld, protocol: u32, body: Body) -> Outcome {
    use bastion_net::carrier::{CarrierRx, CarrierTx};
    use bastion_net::conn::{self, Host, Via};
    use bastion_net::devices::DeviceStore;
    use bastion_net::local::LocalListener;
    use bastion_protocol::message::{HostFrame, decode_host, encode_client};
    use bastion_protocol::pb::client_message::Body as FromClient;
    use bastion_protocol::pb::host_message::Body as FromHost;

    let paths = Paths::new(w.top.join("root"));
    let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
    let device_id = new_id();
    let token = devices.issue(&device_id, "a Mac").expect("a token");
    let (_stopping, stopped) = tokio::sync::watch::channel(false);
    let host = Host {
        name: "Test Host".into(),
        build: bastion_core::BUILD.into(),
        devices,
        registry: w.registry.clone(),
        stopping: stopped,
    };
    let socket = paths.state().join(format!("s{protocol}.sock"));
    let listener = LocalListener::bind(&socket).expect("the local socket");
    let serving = tokio::spawn(async move {
        if let Ok((rx, tx)) = listener.accept().await {
            conn::serve(rx, tx, "test".into(), Via::Local, host).await;
        }
    });
    let (mut rx, mut tx) = bastion_net::local::connect(&socket).await.expect("connect");
    let send = |body: FromClient| encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes");
    tx.send(
        send(FromClient::Hello(pb::Hello {
            protocol,
            protocol_min: 1,
            build: "another-build".into(),
            device_id,
            token,
            session_id: new_id(),
            ..Default::default()
        }))
        .into(),
    )
    .await
    .expect("hello");
    let command_id = new_id();
    let mut asked = false;
    loop {
        let frame = tokio::time::timeout(Duration::from_secs(30), rx.recv())
            .await
            .expect("in time")
            .expect("a frame")
            .expect("not closed");
        let HostFrame::Message(message) = decode_host(&frame).expect("decodes") else {
            continue;
        };
        match message.body {
            Some(FromHost::Welcome(welcome)) => {
                assert_eq!(welcome.protocol, protocol);
                let command = pb::Command {
                    command_id: command_id.clone(),
                    body: Some(body.clone()),
                };
                tx.send(send(FromClient::Command(command)).into()).await.expect("send");
                asked = true;
            }
            Some(FromHost::CommandResult(result)) if asked && result.command_id == command_id => {
                serving.abort();
                return result.result.expect("a result");
            }
            _ => {}
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e901_protocol_1_refuses_search_files_and_protocol_2_answers_it() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    match over_protocol(&w, 1, search_body(id, "test")).await {
        Outcome::Error(error) => {
            assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
            assert_eq!(error.message, "This command needs protocol 2.");
        }
        other => panic!("not refused: {other:?}"),
    }
    match over_protocol(&w, 2, search_body(id, "test")).await {
        Outcome::SearchResults(results) => {
            assert_eq!(lines(&results), [("README.md".into(), 1, "# test".into())]);
        }
        other => panic!("not search_results: {other:?}"),
    }
    w.registry.shutdown().await;
}
