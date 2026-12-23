//! Every number of CONTRACTS.md section 5, of CONTRACTS-2.md section 10, of
//! CONTRACTS-3.md section 12, of CONTRACTS-6.md section 14, of
//! CONTRACTS-5.md section 20, of CONTRACTS-4.md section 16, of
//! CONTRACTS-7.md section 14, of CONTRACTS-8.md section 12, of
//! CONTRACTS-9.md section 5, of CONTRACTS-10.md section 1, of
//! CONTRACTS-13.md section 1 and of CONTRACTS-30.md 2.5. Code never writes
//! one of these numbers a second time. The Swift copy is `Limits.swift` in
//! BastionKit.

use std::time::Duration;

pub use bastion_protocol::frame::{HEADER_LEN, MAX_MESSAGE_FRAME, MAX_TERMINAL_FRAME, MAX_TERMINAL_PAYLOAD};

/// A viewer that is at most this far behind gets the exact bytes (32 MiB).
/// Farther behind, it gets a snapshot.
pub const RESUME_WINDOW_BYTES: u64 = 32 * 1024 * 1024;

/// Lines of scrollback in a snapshot, above the screen.
pub const SNAPSHOT_LINES: usize = 5_000;

/// Output of a terminal is grouped in windows of this length. The first
/// chunk after an idle time goes out at once.
pub const OUTPUT_WINDOW: Duration = Duration::from_millis(5);

/// A client drops input that waited longer than this, with a notice.
pub const INPUT_MAX_AGE: Duration = Duration::from_secs(2);

/// A client sends a ping this often.
pub const PING_INTERVAL: Duration = Duration::from_secs(10);

/// Two missed pings, plus half an interval for the third one to arrive: a
/// host that got no frame for this long closes.
pub const PING_TIMEOUT: Duration = Duration::from_secs(25);

/// `hello` must arrive this soon after the connection opens.
pub const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);

/// The first frame of a connection is at most this large (64 KiB). A real
/// `hello` is a few hundred bytes, and a peer that has shown no token yet
/// gets little memory.
pub const MAX_HELLO_BYTES: usize = 64 * 1024;

/// The log of one terminal keeps at most this many bytes of one UTC day
/// (256 MiB, owner decision 9). Above it, the start and the end of the day
/// stay and the middle goes.
pub const LOG_DAY_LIMIT_BYTES: u64 = 256 * 1024 * 1024;

/// Size of one segment file of a terminal log (8 MiB).
pub const LOG_SEGMENT_BYTES: u64 = 8 * 1024 * 1024;

/// At a start, `bastiond.log` or `keeper.log` larger than this (512 MiB)
/// moves to `.log.1`, in place of the older one.
pub const ENGINE_LOG_BYTES: u64 = 512 * 1024 * 1024;

/// Wait after each step of the stop sequence: interrupt, terminate, kill.
pub const STOP_STEP_WAIT: Duration = Duration::from_secs(2);

/// A stored command result is kept this long (7 days).
pub const COMMAND_RESULT_TTL: Duration = Duration::from_secs(7 * 24 * 60 * 60);

/// A terminal is at least this big and at most this big, in both directions.
pub const MIN_TERMINAL_SIZE: u16 = 2;
pub const MAX_TERMINAL_SIZE: u16 = 1_000;

/// The size of a terminal when `open_terminal` gives 0 for both.
pub const DEFAULT_COLS: u16 = 80;
pub const DEFAULT_ROWS: u16 = 24;

/// An unfinished escape sequence at the end of the output is held back this
/// long, so that a terminal query can be removed whole (section 7.5).
pub const SEQUENCE_HOLD: Duration = Duration::from_millis(50);

/// An unfinished escape sequence is held back up to this many bytes.
pub const SEQUENCE_HOLD_BYTES: usize = 4_096;

/// Input that waits for a program that does not read it, at most (4 MiB).
/// More input for that terminal is refused with `LIMIT_EXCEEDED`.
pub const INPUT_QUEUE_BYTES: usize = 4 * 1024 * 1024;

/// Answers of the host to terminal queries are dropped while more than this
/// (64 KiB) waits for a program that does not read.
pub const ANSWER_QUEUE_BYTES: usize = 64 * 1024;

/// The screen model takes the output of a terminal in pieces of this size
/// (4 KiB), and looks for input, a stop or a snapshot between two pieces.
pub const OUTPUT_SLICE_BYTES: usize = 4 * 1024;

/// A snapshot that is taken inside an unfinished sequence lets the viewer
/// read the head of that sequence again from the log, up to this many bytes
/// (64 KiB). Inside a longer one the snapshot holds only the two bytes that
/// open it, and the viewer goes on at the end of the log.
pub const SNAPSHOT_HEAD_BYTES: usize = 64 * 1024;

/// The title of a terminal is at most this long. A longer one is cut at a
/// character border.
pub const TITLE_MAX_BYTES: usize = 256;

/// The pause between the two size changes that make a program draw again.
pub const REDRAW_PAUSE: Duration = Duration::from_millis(30);

/// The keyboard protocol stack of a terminal holds at most this many entries.
pub const KEYBOARD_STACK_MAX: usize = 16;

/// The pong of the wake probe must arrive this soon (client side).
pub const PROBE_TIMEOUT: Duration = Duration::from_secs(2);

/// `bastion doctor` warns below this much free disk space (30 GB).
pub const DISK_LOW_BYTES: u64 = 30_000_000_000;

/// The port of the stable engine on a host, and of the test engine.
pub const PORT_STABLE: u16 = 7433;
pub const PORT_TEST: u16 = 7434;

/// Longest path of a Unix socket that macOS takes, without the final zero.
pub const MAX_SOCKET_PATH: usize = 103;

// ---------------------------------------------------------------- part 2
// The numbers of CONTRACTS-2.md section 10.

/// The first port of the first block of a workspace.
pub const PORT_FIRST: u32 = 41_000;

/// Ports in the block of one workspace.
pub const PORT_BLOCK: u32 = 10;

/// The last port that a block may hold.
pub const PORT_LAST: u32 = 65_529;

/// Lines of the city list.
pub const CITY_COUNT: usize = 250;

/// Cities that the name step tries before it gives up.
pub const NAME_TRIES: usize = 50;

/// The highest number after a name: `caracas-99` for a workspace, `alpha 99`
/// for a project.
pub const NAME_SUFFIX_MAX: u32 = 99;

/// The title of a workspace, in characters: the one that a small model
/// made and the one that the owner set (CONTRACTS-2.md 6.7).
pub const WORKSPACE_TITLE_MAX: usize = 60;

/// What of the first message the small model reads for a workspace title,
/// in characters (CONTRACTS-2.md 6.7).
pub const WORKSPACE_TITLE_INPUT_MAX: usize = 2_000;

/// One small call for a workspace title: then its process group is killed
/// and the title comes from the first words (CONTRACTS-2.md 6.7).
pub const WORKSPACE_TITLE_WAIT: Duration = Duration::from_secs(30);

/// The name of a group of workspaces, in characters, and also its glyph and
/// its color (CONTRACTS-2.md 6.8).
pub const WORKSPACE_GROUP_NAME_MAX: usize = 40;

/// Workspaces of one host in the state CREATING at one time.
pub const WORKSPACES_CREATING_MAX: u32 = 16;

/// Files that one copy step copies.
pub const COPY_FILES_MAX: usize = 1_000;

/// One file of the copy list (10 MiB). A bigger one is left out.
pub const COPY_FILE_MAX_BYTES: u64 = 10 * 1024 * 1024;

/// The project file `bastion.json`.
pub const PROJECT_FILE_MAX_BYTES: u64 = 65_536;

/// Part 32 (CONTRACTS-32.md section 10): the side of the image of a project
/// that travels, in pixels: 30 points at 3x on the iPhone.
pub const PROJECT_ICON_SIDE: u32 = 96;

/// The smallest side of an image of a project that the engine keeps.
pub const PROJECT_ICON_MIN_SIDE: u32 = 16;

/// One image of a project.
pub const PROJECT_ICON_MAX_BYTES: usize = 16_384;

/// The images of all projects of one host together: each travels in every
/// host snapshot, one frame of `MAX_MESSAGE_FRAME`.
pub const PROJECTS_ICONS_TOTAL_MAX_BYTES: usize = 524_288;

/// A found image file, and one `read_project_icon_file` (768 KiB).
pub const PROJECT_ICON_FILE_MAX_BYTES: u64 = 786_432;

/// Found icons in one `list_project_icons`.
pub const PROJECT_ICONS_MAX: usize = 60;

/// The path of a pick or of a read, in bytes.
pub const PROJECT_ICON_PATH_MAX: usize = 1_024;

/// Files that the walk of a project of kind `FOLDER` looks at.
pub const PROJECT_ICON_WALK_MAX: usize = 20_000;

/// A long side at most this many times the short side is close to square.
pub const PROJECT_ICON_SQUARE_RATIO: f64 = 1.25;

/// Folder tokens that an engine keeps in memory.
pub const FOLDER_TOKENS_MAX: usize = 10_000;

/// Entries of one `list_folder`.
pub const FOLDER_LIST_MAX: usize = 2_000;

/// Repositories of one `list_repos`.
pub const REPO_LIST_MAX: usize = 1_000;

/// One run of `git` or `gh`.
pub const TOOL_TIMEOUT: Duration = Duration::from_secs(120);

/// `gh repo clone`.
pub const CLONE_TIMEOUT: Duration = Duration::from_secs(1_800);

/// What the engine keeps of the output of a tool. The end is kept.
pub const TOOL_OUTPUT_MAX_BYTES: usize = 65_536;

/// After a tool ended, the engine reads its output this much longer: a
/// process that the tool left behind can hold the pipe open.
pub const TOOL_DRAIN: Duration = Duration::from_secs(1);

/// Between two looks at `behind` and `ahead` of a workspace that is not archived (CONTRACTS-17.md 8.1).
pub const GIT_STATE_INTERVAL: Duration = Duration::from_secs(30);

/// Between two fetches of a project.
pub const FETCH_INTERVAL: Duration = Duration::from_secs(600);

/// Descriptors that the Keeper holds.
pub const KEEPER_MAX: usize = 1_024;

/// An ID in a Keeper request, in bytes.
pub const KEEPER_ID_MAX: usize = 64;

/// The engine waits this long for an answer of the Keeper.
pub const KEEPER_WAIT: Duration = Duration::from_secs(2);

/// Between two tries to reach a Keeper that died.
pub const KEEPER_RETRY: Duration = Duration::from_secs(1);

// ---------------------------------------------------------------- part 3
// The numbers of CONTRACTS-3.md section 12.

/// The head of one record of a chat journal: length, source, time, CRC.
pub const JOURNAL_RECORD_HEAD: usize = 17;

/// The payload of one record of a chat journal: one frame (64 MiB).
pub const JOURNAL_RECORD_MAX_BYTES: usize = 64 * 1024 * 1024;

/// A segment of a chat journal that holds this much or more is full: the
/// next record starts the next segment (64 MiB).
pub const JOURNAL_SEGMENT_MAX_BYTES: u64 = 64 * 1024 * 1024;

/// One encoded `SessionEvent`. It is below `MAX_MESSAGE_FRAME`, so an event
/// always fits in one message frame.
pub const SESSION_EVENT_MAX_BYTES: usize = 917_504;

/// The text of a text item or of a reasoning item, or of one text block of
/// a prompt, in an event (512 KiB). The start is kept.
pub const ITEM_TEXT_EVENT_MAX_BYTES: usize = 524_288;

/// A notice, the description of an approval, or the error message of a
/// turn, in an event (64 KiB). The start is kept.
pub const EVENT_TEXT_MAX_BYTES: usize = 65_536;

/// An ID, a name, a model, a version, a status or a path that an event takes
/// from a frame or a note. The start is kept.
pub const EVENT_NAME_MAX_BYTES: usize = 512;

/// Entries of one list of an event: the tools, the commands or the
/// capabilities of a session, the windows of a limit frame, the models of
/// a usage, the blocks of a message. The first ones are kept.
pub const EVENT_LIST_MAX: usize = 512;

/// The blocks of one message in an event, all together: their texts, and
/// the paths and media types of their attachments (768 KiB). A prompt that
/// the engine accepted is below it. The first blocks are kept.
pub const ITEM_BLOCKS_EVENT_MAX_BYTES: usize = 786_432;

/// The text of one block of an accepted prompt, in its event and in a reset.
pub const PROMPT_PREVIEW_MAX_BYTES: usize = 4_096;

/// The output of a tool call in an event. The start is kept.
pub const TOOL_OUTPUT_EVENT_MAX_BYTES: usize = 262_144;

/// The input of a tool call in an event.
pub const TOOL_INPUT_EVENT_MAX_BYTES: usize = 262_144;

/// The text of a streaming item that the engine keeps for a late subscriber
/// (512 KiB). The end is kept.
pub const OPEN_ITEM_TEXT_MAX_BYTES: usize = 524_288;

/// Characters of the title of a chat: the one that the engine makes from a
/// prompt, and the one that the owner sets.
pub const CHAT_TITLE_MAX: usize = 80;

/// Characters of the title of a tool call.
pub const TOOL_TITLE_MAX: usize = 80;

/// Chats of one workspace.
pub const CHATS_MAX: usize = 200;

/// Blocks of one prompt.
pub const PROMPT_BLOCKS_MAX: usize = 50;

/// The text of one prompt, all its text blocks together (512 KiB).
pub const PROMPT_TEXT_MAX_BYTES: usize = 524_288;

/// An attached picture above this is not sent to the agent as a picture:
/// its path is sent as text (5 MiB).
pub const ATTACHMENT_IMAGE_MAX_BYTES: u64 = 5 * 1024 * 1024;

/// Accepted prompts of one chat that wait for their turn.
pub const PROMPT_QUEUE_MAX: usize = 20;

/// Agent processes of one engine at one time.
pub const AGENT_PROCESSES_MAX: usize = 20;

/// The engine waits this long for the answer of an agent to `initialize`,
/// counted from the last line of the agent, while no hook of the owner runs.
/// 60, not 30: on the 14 under 20 starts, `claude` stayed silent more than
/// 30 seconds after its hooks before it answered (test 13, 12 Nov).
pub const AGENT_INIT_WAIT: Duration = Duration::from_secs(60);

/// The longest wait for the answer to `initialize`, hooks or not.
pub const AGENT_INIT_MAX: Duration = Duration::from_secs(180);

/// After the engine closed the stdin of an agent, before `SIGTERM`.
pub const AGENT_STOP_WAIT: Duration = Duration::from_secs(5);

/// After `SIGTERM` to an agent, before `SIGKILL`.
pub const AGENT_KILL_WAIT: Duration = Duration::from_secs(2);

/// A planned stop of the engine waits this long for its agent processes,
/// then it goes on: `AGENT_STOP_WAIT` and `AGENT_KILL_WAIT`, and a margin of
/// 5 seconds for the rest of a group, the last output and the note `exit`.
pub const AGENTS_STOP_MAX: Duration = Duration::from_secs(12);

/// The engine waits this long for the `result` after an interrupt. Then it
/// stops the process.
pub const AGENT_INTERRUPT_WAIT: Duration = Duration::from_secs(15);

/// An agent process whose chat was idle this long is stopped (1 hour).
pub const AGENT_IDLE_STOP: Duration = Duration::from_secs(3_600);

/// What the log of the engine keeps of one stderr line of an agent.
pub const AGENT_STDERR_LINE_MAX: usize = 4_096;

/// Turns that a reset of a `session:` stream sends.
pub const SESSION_REPLAY_TURNS: u32 = 20;

/// One encoded `SessionReset`: the chat, the previews of its queue and its
/// pending approvals. Below `MAX_MESSAGE_FRAME`, so a reset always fits in
/// one message frame.
pub const SESSION_RESET_MAX_BYTES: usize = 786_432;

/// Encoded events of one `read_events`. One event alone can be above it,
/// and still fits in a frame.
pub const READ_EVENTS_MAX_BYTES: usize = 786_432;

/// Events that wait for one subscriber of a `session:` stream. A subscriber
/// whose queue is full gets a reset.
pub const SESSION_SUBSCRIBER_QUEUE: usize = 2_048;

/// An untracked file above this is left out of a checkpoint (10 MiB).
pub const CHECKPOINT_FILE_MAX_BYTES: u64 = 10 * 1024 * 1024;

/// Skipped files that one checkpoint records.
pub const CHECKPOINT_SKIPPED_MAX: usize = 200;

/// Rows of one `list_checkpoints`.
pub const CHECKPOINT_LIST_MAX: usize = 500;

/// The data of one `upload_attachment` (512 KiB). A message frame is 1 MiB.
pub const UPLOAD_CHUNK_MAX_BYTES: usize = 524_288;

/// One attached file (32 MiB).
pub const ATTACHMENT_MAX_BYTES: u64 = 32 * 1024 * 1024;

/// An upload that did not end is removed at an engine start after this
/// (24 hours).
pub const UPLOAD_PART_MAX_AGE: Duration = Duration::from_secs(86_400);

/// One JSON-RPC message between an agent and the tool hub, both ways.
pub const HUB_MESSAGE_MAX_BYTES: usize = 262_144;

/// At most one limit probe for an account in this time.
pub const PROBE_MIN_INTERVAL: Duration = Duration::from_secs(30);

/// The wait after a limit probe that gave no window (5 minutes). It is
/// twice as long after each such probe.
pub const PROBE_BACKOFF_FIRST: Duration = Duration::from_secs(300);

/// The longest wait between two limit probes that give no window (1 hour).
pub const PROBE_BACKOFF_MAX: Duration = Duration::from_secs(3_600);

/// The engine waits this long for the answer of a limit probe process.
pub const PROBE_WAIT: Duration = Duration::from_secs(30);

/// A look at a folder of the owner before a command uses it (CONTRACTS-2.md
/// 5.4): macOS can hold it behind a question on the screen of the host.
pub const FOLDER_ACCESS_WAIT: Duration = Duration::from_secs(5);

/// A look at a folder that has not ended is joined until it is this old;
/// then a command looks again (CONTRACTS-2.md 5.3b): macOS can keep a read
/// blocked after the owner allowed the engine.
pub const FOLDER_LOOK_MAX_AGE: Duration = Duration::from_secs(30);

/// Looks at folders of one engine that have not ended, past which no fresh
/// look starts at a folder that has one (CONTRACTS-2.md 5.3b).
pub const FOLDER_LOOKS_STUCK_MAX: usize = 8;

// ------------------------------------------------ part 6 (CONTRACTS-6.md 14)

/// Entries of one `list_files`.
pub const FILE_LIST_PAGE: usize = 5_000;

/// Encoded entries of one `list_files` (768 KiB).
pub const FILE_LIST_PAGE_BYTES: usize = 786_432;

/// Files of the roots of one `list_files`, or of a project of kind `FOLDER`.
pub const FILE_LIST_MAX: usize = 200_000;

/// The data of one `read_file` (512 KiB). A bigger file has no revision and
/// opens read-only.
pub const FILE_READ_MAX_BYTES: u64 = 524_288;

/// Viewport and deadline for a static preview of a workspace artifact.
pub const ARTIFACT_PREVIEW_WIDTH: u32 = 1_280;
pub const ARTIFACT_PREVIEW_HEIGHT: u32 = 800;
pub const ARTIFACT_PREVIEW_TIMEOUT: Duration = SEARCH_TIMEOUT;
pub const ARTIFACT_GRID_TWO: u32 = 640;
pub const ARTIFACT_GRID_THREE: u32 = 1_040;

/// The data of one `write_file` (512 KiB).
pub const FILE_WRITE_MAX_BYTES: usize = 524_288;

/// The app reads the revision of the open file this often.
pub const FILE_POLL_INTERVAL: Duration = Duration::from_secs(3);

/// The app reads the list and the diff this often, while they are shown.
pub const LIST_POLL_INTERVAL: Duration = Duration::from_secs(10);

/// Files of one `diff_workspace`.
pub const DIFF_FILES_MAX: usize = 2_000;

/// Encoded files of one `diff_workspace` (768 KiB).
pub const DIFF_LIST_BYTES: usize = 786_432;

/// The text of one `diff_file` (512 KiB).
pub const DIFF_FILE_MAX_BYTES: usize = 524_288;

/// A push, with its hooks.
pub const PUSH_TIMEOUT: Duration = Duration::from_secs(300);

/// Characters of the title of a pull request.
pub const PR_TITLE_MAX: usize = 256;

/// The body of a pull request (64 KiB).
pub const PR_BODY_MAX_BYTES: usize = 65_536;

/// Between two asks of the pull requests of a project.
pub const PR_INTERVAL: Duration = Duration::from_secs(30);

/// Pull requests of one ask.
pub const PR_LIST_MAX: usize = 200;

/// Raw GitHub timestamp including any fraction and time zone.
pub const GITHUB_TIME_MAX_BYTES: usize = 35;

/// Checks of one pull request in the `git:` stream.
pub const CHECKS_MAX: usize = 100;

/// Comments, and reviews, of one `read_pull_request`: the newest of each
/// (CONTRACTS-6.md 5.7.2).
pub const PR_COMMENTS_MAX: usize = 50;

/// The body of one comment or review of `read_pull_request` (4 KiB). With
/// the body of the pull request and its checks, a whole answer stays far
/// below `MAX_MESSAGE_FRAME`.
pub const PR_COMMENT_MAX_BYTES: usize = 4_096;

/// Entries of `lost` of one `preview_archive`.
pub const LOST_LIST_MAX: usize = 1_000;

/// Encoded entries of `lost` (384 KiB). The choices of an archive repeat
/// its paths: both fit in a frame.
pub const LOST_LIST_BYTES: usize = 393_216;

/// A NUL in these first bytes makes a file binary (the rule of git).
pub const BINARY_SNIFF_BYTES: usize = 8_000;

/// A `.bastion-write-*` file older than this is a leftover of a crash.
pub const WRITE_LEFTOVER_AGE: Duration = Duration::from_secs(3_600);

/// Ports listed for one workspace.
pub const PORTS_MAX: usize = 64;

/// Characters of the command of a listed port (CONTRACTS-6.md 11.1).
pub const PORT_COMMAND_MAX_CHARS: usize = 80;

/// Folder names that a build makes again (ARCHITECTURE.md 22.6).
pub const REBUILD_FOLDERS: [&str; 11] = [
    "node_modules",
    ".venv",
    "venv",
    "target",
    ".next",
    ".turbo",
    "DerivedData",
    "__pycache__",
    ".pytest_cache",
    ".gradle",
    "Pods",
];

/// Between two notifications of one chat, in the app.
pub const NOTIFY_MIN_GAP: Duration = Duration::from_secs(30);

/// A limit sample newer than this counts when the engine looks for the
/// next account at a limit (15 minutes).
pub const LIMIT_SAMPLE_FRESH: Duration = Duration::from_secs(900);

/// To-do 23 (CONTRACTS-6.md 9.4): a chat that waits at a limit continues
/// this long after the reset of its account, so that the reset is done.
pub const LIMIT_RESET_GRACE: Duration = Duration::from_secs(60);

/// To-do 23: the space between two chats that continue at one reset, so
/// that 20 chats do not start in the same second.
pub const LIMIT_RESET_SPACING: Duration = Duration::from_secs(30);

/// Optional longest waits measured before reset grace (CONTRACTS-reset-window).
pub const LIMIT_RESET_SHORT_WAIT: Duration = Duration::from_secs(5 * 3_600);
pub const LIMIT_RESET_DAY_WAIT: Duration = Duration::from_secs(24 * 3_600);

/// Rows of one `usage_query`.
pub const USAGE_ROWS_MAX: usize = 5_000;

/// Encoded rows of one `usage_query` (768 KiB).
pub const USAGE_REPORT_BYTES: usize = 786_432;
/// Local workspace warning choices in percent (CONTRACTS-usage-warning).
pub const USAGE_WARN_PERCENTS: [u8; 3] = [75, 90, 95];
pub const DEFAULT_USAGE_WARN_PERCENT: u8 = USAGE_WARN_PERCENTS[1];
/// Distinct tools in the folded Agents monitor (CONTRACTS-monitor).
pub const MONITOR_TOOLS_SHOWN: usize = 4;

/// Encoded samples of one `limit_history` (768 KiB).
pub const LIMIT_REPORT_BYTES: usize = 786_432;

/// Between two looks at the ports that listen.
pub const PORT_SCAN_INTERVAL: Duration = Duration::from_secs(5);

/// One run of `lsof` or `ps` for a scan of the ports. A forward waits for
/// a scan, so this is short.
pub const PORT_SCAN_TIMEOUT: Duration = Duration::from_secs(10);

/// The client side of a forward waits this long for the answer of the host
/// to one connection.
pub const FORWARD_DIAL_TIMEOUT: Duration = Duration::from_secs(5);

/// One WebSocket message of a forward (64 KiB).
pub const FORWARD_CHUNK_BYTES: usize = 65_536;

/// Forwards of one app.
pub const FORWARDS_MAX: usize = 20;

/// Connections of one forward.
pub const FORWARD_CONNECTIONS_MAX: usize = 64;

// ------------------------------------------------ part 5 (CONTRACTS-5.md 20)

/// Entries of the registry of agents.
pub const AGENTS_MAX: usize = 32;

/// Characters of an `agent_id`, and of the ID of a model provider.
pub const AGENT_ID_MAX: usize = 32;

/// Characters of the name of an agent.
pub const AGENT_NAME_MAX: usize = 60;

/// Entries of the `command` of an agent.
pub const AGENT_ARGS_MAX: usize = 32;

/// One entry of the `command` of an agent (1 KiB).
pub const AGENT_ARG_MAX_BYTES: usize = 1_024;

/// Variables of one agent entry.
pub const AGENT_ENV_MAX: usize = 32;

/// Characters of the name of a variable of an agent entry.
pub const AGENT_ENV_NAME_MAX: usize = 128;

/// The value of a variable of an agent entry (4 KiB).
pub const AGENT_ENV_VALUE_MAX_BYTES: usize = 4_096;

/// One encoded `Agent` (16 KiB). `AGENTS_MAX` of them are half of a message
/// frame.
pub const AGENT_ENTRY_MAX_BYTES: usize = 16_384;

/// Models of one model provider.
pub const AGENT_MODELS_MAX: usize = 100;

/// For `<program> --version` and for `login status` of `check_agent`, and
/// for `debug config` and `debug agent` of OpenCode (CONTRACTS-5.md 3.5, 7.1).
pub const AGENT_STATUS_WAIT: Duration = Duration::from_secs(10);

/// A status of `check_agent` is kept this long, for each agent and account.
pub const AGENT_STATUS_FRESH: Duration = Duration::from_secs(60);

/// For the answer to a host request after the handshake (`turn/start`,
/// `turn/interrupt`). Not for `session/prompt`, which is open for the whole
/// turn (CONTRACTS-5.md 5.2).
pub const AGENT_REQUEST_WAIT: Duration = Duration::from_secs(60);

/// For the start notification of the hub entry of Codex. Codex itself gives
/// a server 30 seconds.
pub const HUB_READY_WAIT: Duration = Duration::from_secs(45);

/// The hashing of the objects of a checkpoint before `restore_checkpoint`
/// (0.5 seconds for 50,502 objects, 25 MB). Over it: `check_needed`
/// (CONTRACTS-5.md section 16 rule 5).
pub const CHECKPOINT_CHECK_WAIT: Duration = Duration::from_secs(20);

/// A config file of a project above this is not plain (64 KiB,
/// CONTRACTS-5.md 5.10).
pub const PROJECT_CONFIG_FILE_MAX_BYTES: u64 = 65_536;

/// Entries of the places of CONTRACTS-5.md 5.10 that a digest covers. Above
/// it: no digest.
pub const PROJECT_CONFIG_FILES_MAX: usize = 500;

/// Bytes of those entries (4 MiB). Above it: no digest.
pub const PROJECT_CONFIG_TOTAL_MAX_BYTES: u64 = 4 * 1024 * 1024;

/// The start of one file in `read_project_config` (8 KiB). The whole answer
/// is at most `FILE_READ_MAX_BYTES`.
pub const PROJECT_CONFIG_SHOW_BYTES: usize = 8_192;

/// Models of one `list_models` (OpenCode sent 401).
pub const MODEL_LIST_MAX: usize = 2_000;

/// Encoded models of one `list_models` (512 KiB).
pub const MODEL_LIST_BYTES: usize = 524_288;

/// A model list of Codex is kept this long for an agent and account (1 hour).
pub const MODEL_LIST_FRESH: Duration = Duration::from_secs(3_600);

/// Choices of one approval. The label and the ID are cut at
/// `EVENT_NAME_MAX_BYTES`.
pub const APPROVAL_CHOICES_MAX: usize = 8;

/// The version of `codex` that the contract suite ran on (CONTRACTS-5.md 3.4).
pub const CODEX_TESTED_VERSION: &str = "0.153.4";

/// The version of `opencode` that the contract suite ran on (CONTRACTS-5.md 3.4).
pub const OPENCODE_TESTED_VERSION: &str = "1.18.28";

/// The `protocolVersion` of ACP that the engine speaks. An agent that
/// answers `initialize` with another one does not start (CONTRACTS-5.md 3.4).
pub const ACP_PROTOCOL_VERSION: u32 = 1;

// ------------------------------------------------ part 4 (CONTRACTS-4.md 16)

/// A hub name, in characters: 64 for a tool name at the model APIs, less
/// `mcp__bastion__` (5.1).
pub const HUB_NAME_MAX: usize = 50;

/// Hub tools in one `tools/list`. The OpenAI API took at most 128 tools (not
/// checked); the agent adds its own.
pub const HUB_TOOLS_MAX: usize = 100;

/// The description of a hub tool for the agent. Each description costs
/// context in every turn.
pub const HUB_DESCRIPTION_MAX_BYTES: usize = 2_048;

/// The result of an outside tool in a reply. Below `HUB_MESSAGE_MAX_BYTES`,
/// with room for JSON escapes.
pub const HUB_RESULT_MAX_BYTES: usize = 196_608;

/// Calls of one `bastion mcp` that wait at once. More parallel calls than an
/// agent makes.
pub const HUB_CALLS_MAX: usize = 8;

/// An engine question waits. The owner may be in another room; a turn must
/// not hang for ever.
pub const HUB_APPROVAL_WAIT: Duration = Duration::from_secs(900);

/// Outside servers of a host. Each one is a process or a connection.
pub const MCP_SERVERS_MAX: usize = 32;

/// A server name, in characters. Leaves 25 for the tool in a hub name.
pub const MCP_SERVER_NAME_MAX: usize = 24;

/// Tools kept for one server. Larger lists exist (GitHub's server has about
/// 100; not checked).
pub const MCP_SERVER_TOOLS_MAX: usize = 200;

/// The input schema of one tool. Above it the tool costs too much context.
pub const MCP_TOOL_SCHEMA_MAX_BYTES: usize = 32_768;

/// Texts of the command of a stdio server. As `AGENT_ARGS_MAX` of part 5.
pub const MCP_COMMAND_ARGS_MAX: usize = 64;

/// One text of the command of a stdio server.
pub const MCP_COMMAND_ARG_MAX_BYTES: usize = 4_096;

/// Environment names of a stdio server.
pub const MCP_ENV_MAX: usize = 32;

/// One environment name of a stdio server, in characters.
pub const MCP_ENV_NAME_MAX: usize = 64;

/// The header name of an HTTP server with the login `HEADER`, in characters.
pub const MCP_HEADER_NAME_MAX: usize = 64;

/// The URL of an HTTP server.
pub const MCP_URL_MAX_BYTES: usize = 2_048;

/// One message from an outside server (4 MiB). A tool result with a picture;
/// cut to `HUB_RESULT_MAX_BYTES` after.
pub const MCP_MESSAGE_MAX_BYTES: usize = 4_194_304;

/// A connect, TLS, one answer of the handshake, one request of OAuth. `npx`
/// downloads a server at its first start.
pub const MCP_CONNECT_WAIT: Duration = Duration::from_secs(30);

/// The answer to one `tools/call`. A tool can run a long job.
pub const MCP_CALL_MAX: Duration = Duration::from_secs(600);

/// The first wait before a server is connected again.
pub const MCP_RETRY_FIRST: Duration = Duration::from_secs(5);

/// The longest wait before a server is connected again.
pub const MCP_RETRY_MAX: Duration = Duration::from_secs(300);

/// `stderr.log` of one server before it moves to `.1` (1 MiB).
pub const MCP_STDERR_LOG_BYTES: usize = 1_048_576;

/// One secret. A token with a long JWT fits.
pub const SECRET_MAX_BYTES: usize = 16_384;

/// A login flow, and the catcher. Time for a login with a second factor.
pub const OAUTH_LOGIN_WAIT: Duration = Duration::from_secs(600);

/// Flows of a host at once.
pub const OAUTH_FLOWS_MAX: usize = 8;

/// A token this close to its end is refreshed first.
pub const OAUTH_REFRESH_EARLY: Duration = Duration::from_secs(60);

/// One answer of discovery, registration or token.
pub const OAUTH_BODY_MAX_BYTES: usize = 65_536;

/// A key of the tool profile: `builtin:opencode:` and a Claude agent MCP name.
pub const TOOL_KEY_MAX_BYTES: usize = 160;

/// A description in the panel. One line, two at most.
pub const TOOL_DESCRIPTION_SHOW_BYTES: usize = 512;

/// An encoded `ChatTools` (768 KiB). Below `MAX_MESSAGE_FRAME`.
pub const CHAT_TOOLS_MAX_BYTES: usize = 786_432;

/// Sub-agents of one organization and family.
pub const SUBAGENTS_MAX: usize = 16;

/// The name of a sub-agent, in characters.
pub const SUBAGENT_NAME_MAX: usize = 32;

/// The description of a sub-agent.
pub const SUBAGENT_DESCRIPTION_MAX_BYTES: usize = 1_024;

/// The prompt of a sub-agent. 16 of them (98,304 bytes) stay below
/// `SUBAGENTS_ARG_MAX_BYTES` with room for the other fields; JSON escapes can
/// still pass it (12.3).
pub const SUBAGENT_PROMPT_MAX_BYTES: usize = 6_144;

/// A model name (of a sub-agent, of `run_agent`, of `create_chat`).
pub const SUBAGENT_MODEL_MAX_BYTES: usize = 128;

/// Tool names of one sub-agent.
pub const SUBAGENT_TOOLS_MAX: usize = 64;

/// The JSON of `--agents`, and the sub-agent part of
/// `OPENCODE_CONFIG_CONTENT`. Linux refuses one argument or environment
/// string above `MAX_ARG_STRLEN`, 131,072 bytes (from memory, not run); the
/// same value on every host.
pub const SUBAGENTS_ARG_MAX_BYTES: usize = 131_000;

/// A nested run waits for its turn. A real coding task takes minutes.
pub const RUN_AGENT_MAX: Duration = Duration::from_secs(1_800);

/// The answer of a nested run for the calling agent.
pub const RUN_AGENT_RESULT_MAX_BYTES: usize = 65_536;

/// Devices of a host.
pub const DEVICES_MAX: usize = 16;

/// The name of a device, in characters.
pub const DEVICE_NAME_MAX: usize = 40;

/// A device command. The card must show all of it.
pub const DEVICE_COMMAND_MAX_BYTES: usize = 8_192;

/// The folder of a device command.
pub const DEVICE_CWD_MAX_BYTES: usize = 1_024;

/// The time limit of a device command when the agent gives none.
pub const DEVICE_RUN_DEFAULT_TIMEOUT: Duration = Duration::from_secs(60);

/// The longest time limit of a device command.
pub const DEVICE_RUN_MAX_TIMEOUT: Duration = Duration::from_secs(600);

/// A device card waits.
pub const DEVICE_APPROVAL_WAIT: Duration = Duration::from_secs(300);

/// Added to the host's wait for the answer; the app runs nothing with less
/// time left (14.4 rule 10). The answer crosses two connections.
pub const DEVICE_REPLY_MARGIN: Duration = Duration::from_secs(15);

/// The time limit of the hub entry of an agent (CONTRACTS-4.md 5.4):
/// `MCP_TOOL_TIMEOUT` of Claude, `tool_timeout_sec` of Codex. Derived, never
/// written a second time: `RUN_AGENT_MAX + HUB_APPROVAL_WAIT +
/// DEVICE_REPLY_MARGIN` (2,715 seconds), above the longest call of each kind
/// with the margin for the interrupt and the reply (engine only).
pub const HUB_CALL_MAX: Duration = RUN_AGENT_MAX.saturating_add(HUB_APPROVAL_WAIT).saturating_add(DEVICE_REPLY_MARGIN);

/// Requests of one device that wait.
pub const DEVICE_PENDING_MAX: usize = 4;

/// The output of a device command. Goes to the agent's context.
pub const DEVICE_OUTPUT_MAX_BYTES: usize = 65_536;

// ------------------------------------------------ part 7 (CONTRACTS-7.md 14)
// `PROTOCOL_VERSION` and `PROTOCOL_VERSION_MIN` stay in `bastion_protocol`.
// `DEVICE_NAME_MAX` and `PORT_STABLE` exist above. The names that are
// "client only" are in `Limits.swift` alone.

/// A nonce of the keyed handshake and of a pairing request: 256 random bits
/// never repeat (CONTRACTS-7.md 3.1).
pub const AUTH_NONCE_BYTES: usize = 32;

/// A P-256 public key, SEC1 uncompressed: the form that `ring` and CryptoKit
/// (`x963Representation`) both read.
pub const P256_PUBLIC_KEY_BYTES: usize = 65;

/// A P-256 signature in the fixed form `r ‖ s`.
pub const P256_SIGNATURE_BYTES: usize = 64;

/// An HMAC-SHA256 of CONTRACTS-7.md 3.3: its full output.
pub const PAIR_PROOF_BYTES: usize = 32;

/// Characters of a pairing code, 5 bits each: 60 random bits (the lead's
/// number, CONTRACTS-7.md 4.2).
pub const PAIR_CODE_CHARS: usize = 12;

/// The life of a pairing offer; also how long a kept outcome lives after the
/// end of its offer, and the longest time that a phone waits (the lead's
/// number, CONTRACTS-7.md 4.2 to 4.6).
pub const PAIR_OFFER_TTL: Duration = Duration::from_secs(600);

/// Proofs that do not hold before an offer ends (the lead's number,
/// CONTRACTS-7.md 4.3 step 8) (engine only).
pub const PAIR_TRIES_MAX: u32 = 5;

/// Failed tries of one peer address that count on one offer: a tailnet node
/// has two addresses, so one device counts at most 4 (CONTRACTS-7.md 4.3
/// step 8) (engine only).
pub const PAIR_TRIES_PER_PEER_MAX: u32 = 2;

/// Addresses in `pair_pending` and `key_challenge`. The count fits the one
/// byte of CONTRACTS-7.md 3.3.
pub const PAIR_ADDRESSES_MAX: usize = 8;

/// A pair link `bastion://pair?...`: fits a QR code of level M
/// (CONTRACTS-7.md 5.1).
pub const PAIR_LINK_MAX_BYTES: usize = 1_024;

/// A push token of Apple in hex: 32 bytes today, and Apple says they can
/// grow (CONTRACTS-7.md 7.3) (engine only).
pub const PUSH_TOKEN_MAX_CHARS: usize = 200;

/// `RegisterPush.topic`, in characters: a bundle ID (engine only).
pub const PUSH_TOPIC_MAX: usize = 100;

/// The title of a push, in characters: one line on a locked screen (engine
/// only).
pub const PUSH_TITLE_MAX: usize = 60;

/// The body of a push, in characters: two lines on a locked screen (engine
/// only).
pub const PUSH_BODY_MAX: usize = 120;

/// The body of one push: Apple's limit for an alert (engine only).
pub const APNS_PAYLOAD_MAX_BYTES: usize = 4_096;

/// The token of Apple is made again after this: Apple refuses one older
/// than an hour, and one made again sooner than 20 minutes (engine only).
pub const APNS_TOKEN_REFRESH: Duration = Duration::from_secs(3_000);

/// One run of `curl` to Apple, as its `--max-time` (engine only).
pub const APNS_TIMEOUT: Duration = Duration::from_secs(10);

/// `apns-expiration`: Apple drops a push that it could not deliver by then
/// (engine only).
pub const PUSH_EXPIRY: Duration = Duration::from_secs(3_600);

// ------------------------------------------------ part 8 (CONTRACTS-8.md 12)
// The names that are "client too" are also in `Limits.swift`.

/// `data` of one `move_read` or `move_write`: far below `MAX_MESSAGE_FRAME`
/// with its envelope (CONTRACTS-8.md 7.6) (client too).
pub const MOVE_CHUNK_BYTES: usize = 524_288;

/// The files of one package, shared folders included (4 GiB): about seven
/// minutes through the app at 10 MB/s (CONTRACTS-8.md 7.3) (client too).
pub const MOVE_PACKAGE_MAX_BYTES: u64 = 4 * 1024 * 1024 * 1024;

/// Free bytes that a target keeps above three times the package at
/// `move_in_begin` (the package, what is unpacked, the checkout) and twice
/// at `move_in_finish`, and that a source keeps above the package
/// (CONTRACTS-8.md 7.3, 7.7, 7.8).
pub const MOVE_DISK_SPARE_BYTES: u64 = 1024 * 1024 * 1024;

/// Entries of one pack; also where the count of the files of a shared folder
/// stops in a preview (CONTRACTS-8.md 7.5). As `FILE_LIST_MAX`.
pub const MOVE_PACK_ENTRIES_MAX: usize = 200_000;

/// A path, or the target of a link, in a pack (CONTRACTS-8.md 7.5).
pub const MOVE_PACK_PATH_MAX_BYTES: usize = 4_096;

/// One encoded `MoveManifest`. It holds five files and the needs of the
/// chats, and travels inside one `move_in_begin` (CONTRACTS-8.md 7.7).
pub const MOVE_MANIFEST_MAX_BYTES: usize = 65_536;

/// `rows.json` of a package, which a target reads whole (CONTRACTS-8.md 7.4).
pub const MOVE_ROWS_MAX_BYTES: u64 = 64 * 1024 * 1024;

/// `origin_url` of a `MoveManifest`, in bytes (CONTRACTS-8.md 7.7 step 2).
pub const MOVE_ORIGIN_MAX_BYTES: usize = 2_048;

/// A project name, an organization name, an account name or a GitHub login
/// (`check_name`, CONTRACTS-2.md 3.1), in characters.
pub const NAME_MAX_CHARS: usize = 64;

/// The longest suffix of a test label (CONTRACTS-8.md 4.1 rule 7), in
/// characters.
pub const LABEL_SUFFIX_MAX: usize = 16;

/// Characters of an SSH name (CONTRACTS-8.md 4.1): the longest host name.
pub const SSH_NAME_MAX: usize = 253;

/// `ConnectTimeout` of ssh and scp (CONTRACTS-8.md 4.1).
pub const MACHINE_CONNECT_TIMEOUT: Duration = Duration::from_secs(15);

/// One run of the probe on a machine (CONTRACTS-8.md 4.1).
pub const MACHINE_PROBE_TIMEOUT: Duration = Duration::from_secs(60);

/// One copy, or one run of the script, in `bastion machine install`. It
/// holds `MACHINE_TURN_WAIT` (CONTRACTS-8.md 4.1).
pub const MACHINE_STEP_TIMEOUT: Duration = Duration::from_secs(900);

/// The wait for the turns of chats that run before the programs of a host
/// are replaced (as step 4b of `deploy-host.sh`, CONTRACTS-8.md 4.3).
pub const MACHINE_TURN_WAIT: Duration = Duration::from_secs(600);

/// Between two looks at the turns that run (CONTRACTS-8.md 4.3).
pub const MACHINE_TURN_STEP: Duration = Duration::from_secs(5);

/// launchd forgets a job that stops: more than the `ExitTimeOut` of the
/// LaunchAgent (CONTRACTS-8.md 4.3).
pub const MACHINE_JOB_WAIT: Duration = Duration::from_secs(40);

/// The new engine answers `doctor` after its start (CONTRACTS-8.md 4.3).
pub const MACHINE_ENGINE_WAIT: Duration = Duration::from_secs(15);

/// Free bytes on the volume of the root that a machine needs for an
/// install (CONTRACTS-8.md 4.4). `DISK_LOW_BYTES` stays the warning.
pub const MACHINE_DISK_MIN_BYTES: u64 = 10_000_000_000;

/// What the tool reads of one run of the script on a machine
/// (CONTRACTS-8.md 4.1).
pub const MACHINE_OUTPUT_MAX_BYTES: usize = 1_048_576;

/// The lowest git of a host: the engine uses `rev-parse --path-format`
/// (CONTRACTS-2.md 11, named in CONTRACTS-8.md 12).
pub const GIT_MIN_VERSION: (u32, u32) = (2, 31);

/// The engines that an update of a host keeps to go back to (CONTRACTS-8.md
/// 5.6): one, `<root>/bin/bastiond.prev` and `bastion.prev`. The scripts
/// hold it in that name, so a change of it is a change of
/// `deploy/machine.sh` and `deploy/deploy-host.sh` (test
/// `e1902_one_previous_engine_in_the_scripts`).
pub const ENGINES_KEPT: usize = 1;

// ------------------------------------------------ search (CONTRACTS-9.md 5)
// Each is also in `Limits.swift`.

/// A query of `search_files`, in UTF-8 (CONTRACTS-9.md 1.1 rule 1).
pub const SEARCH_QUERY_MAX_BYTES: usize = 1_024;

/// Characters of a trimmed query before a search runs: a shorter one gives
/// an empty result and runs nothing (the web's, CONTRACTS-9.md 1.1 rule 1).
pub const SEARCH_QUERY_MIN_CHARS: usize = 2;

/// Lines of one `search_results` (the web's, CONTRACTS-9.md 1.1 rule 3).
pub const SEARCH_LINES_MAX: usize = 500;

/// The text of one line in a result. A longer line is cut at a character
/// boundary (CONTRACTS-9.md 1.1 rule 3).
pub const SEARCH_LINE_MAX_BYTES: usize = 1_000;

/// What of one line is scanned for matches: a minified file can have a line
/// of megabytes (CONTRACTS-9.md 1.1 rule 6).
pub const SEARCH_LINE_SCAN_MAX_BYTES: usize = 65_536;

/// Encoded `files` of one result (768 KiB, as `FILE_LIST_PAGE_BYTES`): the
/// result fits in a message frame (CONTRACTS-9.md 1.1 rules 3 and 8).
pub const SEARCH_RESULT_BYTES: usize = 786_432;

/// Matching lines counted before the count stops, and the result says that
/// it is not complete (CONTRACTS-9.md 1.1 rule 3, section 2).
pub const SEARCH_COUNT_MAX: usize = 50_000;

/// One search. At its end the run stops, and what was found until then is
/// the answer (CONTRACTS-9.md 1.1 rule 3, section 2).
pub const SEARCH_TIMEOUT: Duration = Duration::from_secs(10);

/// The app: from the last key to the search (app only, CONTRACTS-9.md 4.2).
pub const SEARCH_DEBOUNCE: Duration = Duration::from_millis(250);

// ------------------------------- ideas and feedback (CONTRACTS-10.md 1)
// Each is also in `Limits.swift`.

/// The `title` of an idea, in UTF-8 bytes, after the trim (CONTRACTS-10.md 2.2).
pub const IDEA_TITLE_MAX_BYTES: usize = 300;

/// The `body` of an idea, and its `summary`, each, in UTF-8 bytes.
pub const IDEA_TEXT_MAX_BYTES: usize = 16_384;

/// The `transcript` of an idea, in UTF-8 bytes.
pub const IDEA_TRANSCRIPT_MAX_BYTES: usize = 524_288;

/// Ideas in one `ideas` (`list_ideas`).
pub const IDEA_LIST_MAX: usize = 1_000;

/// Encoded `ideas` of one `ideas` (768 KiB, below `MAX_MESSAGE_FRAME`).
pub const IDEA_LIST_BYTES: usize = 786_432;

// Weekly report bounds and UTC schedule (CONTRACTS-habits.md).
pub const HABIT_MAX: usize = 32;
/// Lines of a collapsed habit note (CONTRACTS-preview-display.md).
pub const HABIT_BRIEF_LINES: usize = 6;
pub const HABIT_HISTORY: usize = 6;
pub const HABIT_UPCOMING: usize = 5;
pub const HABIT_EPOCH_MS: u64 = 367_200_000;
pub const HABIT_WEEK_MS: u64 = 604_800_000;
pub const HABIT_CHECK_EVERY: Duration = Duration::from_secs(60);
pub const HABIT_PAST_MS: u64 = 14_400_000;
pub const HABIT_FUTURE_MS: u64 = 28_800_000;
pub const HABIT_BUCKET_MS: u64 = 600_000;
pub const HABIT_AXIS_MS: u64 = 7_200_000;

/// The `title` of a feedback, in UTF-8 bytes, after the trim (CONTRACTS-10.md 3).
pub const FEEDBACK_TITLE_MAX_BYTES: usize = 300;

/// The `details` of a feedback, in UTF-8 bytes.
pub const FEEDBACK_DETAILS_MAX_BYTES: usize = 16_384;

/// Feedback from one chat in the last 60 minutes: one more is refused.
pub const FEEDBACK_PER_HOUR: usize = 10;

/// Feedback in one `feedback_list` (`list_feedback`).
pub const FEEDBACK_LIST_MAX: usize = 500;

/// The call to ElevenLabs of `start_voice`, connect and answer together
/// (CONTRACTS-10.md section 4).
pub const VOICE_START_TIMEOUT: Duration = Duration::from_secs(10);

// The voice agent, version 2: CONTRACTS-11.md section 1. Each is also in
// `Limits.swift`.

/// Mono PCM for the Talk stream (CONTRACTS-11.md §3).
pub const TALK_SAMPLE_HZ: u32 = 16_000;
/// Keep the last spoken words on release (CONTRACTS-mac-talk.md §2).
pub const TALK_HOLD_TAIL_MS: u64 = 1_200;

/// The `pcm` of one `talk_audio`, in bytes (0.5 s of 16 kHz 16 bit mono).
pub const TALK_AUDIO_MAX_BYTES: usize = 16_000;

/// Pieces of the agent's audio that wait for the phone; a new one is
/// dropped when the queue is full (CONTRACTS-11.md 3.4).
pub const TALK_AUDIO_QUEUE: usize = 64;

/// No `talk_audio` for this long: the phone is gone and the part ends.
pub const TALK_NO_AUDIO_END: Duration = Duration::from_secs(30);

/// The `text` of one line of a talk, in UTF-8 bytes, cut at a character
/// boundary.
pub const TALK_LINE_MAX_BYTES: usize = 16_384;

/// Lines of one talk; later lines are not stored.
pub const TALK_LINES_MAX: usize = 4_000;

/// `first_line` of a talk in a list, in UTF-8 bytes.
pub const TALK_FIRST_LINE_MAX_BYTES: usize = 200;

/// Talks in one `talks` (`list_talks`).
pub const TALK_LIST_MAX: usize = 500;

/// Encoded `talks` of one `talks` (768 KiB, below `MAX_MESSAGE_FRAME`).
pub const TALK_LIST_BYTES: usize = 786_432;

/// The earlier lines that a resume gives the agent, in UTF-8 bytes: the
/// newest whole lines that fit (CONTRACTS-11.md 3.7).
pub const TALK_RESUME_CONTEXT_BYTES: usize = 65_536;

/// After a part ends, when the host asks ElevenLabs for its title and
/// summary, each counted from the end (CONTRACTS-11.md 3.6).
pub const TALK_SUMMARY_WAITS: [Duration; 3] = [Duration::from_secs(30), Duration::from_secs(120), Duration::from_secs(600)];

// Bastion's own voice agent: CONTRACTS-23.md section 1.

/// Silence that ends a phrase of the owner, for the ears (Azure Speech).
pub const VOICE_SILENCE_MS: u32 = 700;

/// After the brain chose to keep listening, this much more silence asks it
/// again, once, whether the owner is done.
pub const VOICE_ASK_AGAIN: Duration = Duration::from_secs(6);

/// How far the voice runs ahead of what the phone plays, so the phone never
/// waits and a cut-in loses little.
pub const VOICE_AHEAD: Duration = Duration::from_millis(1_000);

/// One piece of the agent's voice to the phone: 0.1 s of 16 kHz 16 bit mono.
pub const VOICE_PIECE_BYTES: usize = 3_200;

/// The wait for Azure Speech to open the ears or to start a sentence.
pub const VOICE_AZURE_WAIT: Duration = Duration::from_secs(10);

/// How long a voice brain process (Codex or ACP) may take to finish its
/// handshake at talk start, or for an ACP model list probe.
pub const VOICE_BRAIN_START_WAIT: Duration = Duration::from_secs(15);

/// The ears are opened again this many times in a part before it is lost.
pub const VOICE_EARS_REOPENS: u32 = 20;

/// The brain when none is stored.
pub const VOICE_DEFAULT_BRAIN: &str = "claude-haiku-5-5";

/// The voice of Bastion's own agent when none is stored.
pub const VOICE_DEFAULT_AZURE_VOICE: &str = "en-US-Iris:MAI-Voice-2.1-Flash";

/// The name of `VOICE_DEFAULT_AZURE_VOICE`.
pub const VOICE_DEFAULT_AZURE_NAME: &str = "Iris";

/// The owner's own prompt of the voice agent, in UTF-8 bytes.
pub const VOICE_PROMPT_MAX_BYTES: usize = 65_536;

/// `voice_name` of the voice settings, in UTF-8 bytes, after the trim.
pub const VOICE_NAME_MAX_BYTES: usize = 100;

/// Voices in one `voices` (one page of ElevenLabs).
pub const VOICES_MAX: usize = 100;

/// The voice when none is stored (Emma, as `deploy/voice-agent/agent.json`).
pub const VOICE_DEFAULT_ID: &str = "56bWURjYFHyYyVf490Dp";

/// The name of `VOICE_DEFAULT_ID`.
pub const VOICE_DEFAULT_NAME: &str = "Emma";

/// The music step when none is stored, as `MusicDuck.standard` of version 1.
pub const VOICE_DEFAULT_MUSIC: &str = "more";

/// Part 28 (CONTRACTS-28.md 3.3): the audio of one dictation, in bytes, ten
/// minutes of 16 kHz 16-bit mono. Then it ends as done does.
pub const DICTATION_MAX_BYTES: usize = 19_200_000;

/// After done, how long the host waits for the last words of Azure Speech
/// (`turn.end`).
pub const DICTATION_DONE_WAIT: Duration = Duration::from_secs(5);

/// The request of a speech to text that writes the words when done.
pub const DICTATION_BATCH_WAIT: Duration = Duration::from_secs(60);

/// Credits left below which a refusal of ElevenLabs (close 3000) is said to
/// be credits that ran out (CONTRACTS-11.md 3.2): about one minute of talk,
/// at the 399 credits of a talk of 25 s measured on 22 Nov 2026. It refused
/// with 123 left: the Starter plan of 23 Nov carried those 123 over (its
/// limit is 30,123), so zero left is not the line.
pub const VOICE_CREDITS_LOW: i64 = 1_000;

/// `web_search` of the voice agent (card EV1): the run of Claude Code that
/// searches is killed after this long, and the agent hears an error. Below
/// the 60 s that `deploy/voice-agent/agent.json` gives ElevenLabs to wait.
pub const VOICE_WEB_SEARCH_TIMEOUT: Duration = Duration::from_secs(45);

/// The turns that the run of `web_search` may take (`--max-turns`): a
/// search or two, and the answer.
pub const VOICE_WEB_SEARCH_TURNS: u32 = 4;

/// The answer of `web_search`, in UTF-8 bytes: more is cut at a character.
/// Two to four spoken sentences are far below it.
pub const VOICE_WEB_SEARCH_ANSWER_MAX_BYTES: usize = 2_000;

/// Each git command of the to-do tools of the voice agent (cards EV1,
/// EV2): the fetch of the to-do file, with the wait for the project's turn,
/// and each read.
pub const VOICE_TODO_GIT_TIMEOUT: Duration = Duration::from_secs(10);

/// How long the text of a project's to-do file is used again before it is
/// fetched again.
pub const VOICE_TODO_CACHE: Duration = Duration::from_secs(60);

/// One answer of `list_todos` (card EV2), in UTF-8 bytes: the lines past it
/// are left out, and a last line says how many and their numbers. About
/// 200 titles, more than twice the owner's list of 23 Nov.
pub const VOICE_TODO_LIST_MAX_BYTES: usize = 16_000;

/// The text of one answer of `read_todo`, in UTF-8 bytes: a longer section
/// is cut at a line, and the agent is told to ask for a part.
pub const VOICE_TODO_READ_MAX_BYTES: usize = 6_000;

/// `add_todo` and `change_todo` (card EV2): the workspaces, each with a chat
/// that opens a pull request of the to-do file, that one talk may start in
/// `VOICE_TODO_STARTS_WINDOW`.
pub const VOICE_TODO_STARTS_PER_HOUR: usize = 5;

/// The window that `VOICE_TODO_STARTS_PER_HOUR` counts in: an hour.
pub const VOICE_TODO_STARTS_WINDOW: Duration = Duration::from_secs(3_600);

/// The owner's yes that `add_todo` and `change_todo` need (card EV2): his
/// newest line of the talk, after the agent's, of at most this many words.
pub const VOICE_TODO_YES_MAX_WORDS: usize = 6;

/// How long `add_todo` and `change_todo` wait for the name of the new
/// workspace; past it they answer without the name.
pub const VOICE_TODO_NAME_WAIT: Duration = Duration::from_secs(10);

/// How long the new workspace of `add_todo` and `change_todo` may take to be
/// ready; past it, its chat is not started and the log says why.
pub const VOICE_TODO_READY_WAIT: Duration = Duration::from_secs(600);

// Ideas on the iPhone, version 2: CONTRACTS-15.md section 1. Each is also in
// `Limits.swift`.

/// `data` of one `put_idea_photo` (896 KiB): one photo is one command, below
/// `MAX_MESSAGE_FRAME` with room for the rest of the frame.
pub const IDEA_PHOTO_MAX_BYTES: usize = 917_504;

/// The photos of one idea.
pub const IDEA_PHOTOS_MAX: usize = 10;

/// `width` and `height` of a photo, each, in pixels.
pub const IDEA_PHOTO_MAX_EDGE: u32 = 4_096;

/// A photo that no saved idea lists is removed after this (7 days), in
/// milliseconds (CONTRACTS-15.md 2.2).
pub const IDEA_PHOTO_UNPLACED_MS: u64 = 7 * 24 * 60 * 60 * 1_000;

/// `url` of an idea, in UTF-8 bytes.
pub const IDEA_URL_MAX_BYTES: usize = 2_048;

// ------------------------------- the database browser (CONTRACTS-13.md 1)
// Each is also in `Limits.swift`. `DATA_HISTORY_MAX` is the app's only. The
// walk of the finder uses `FILE_LIST_MAX`, and a file it reads
// `FILE_READ_MAX_BYTES`.

/// Default port for a Redis URL with no explicit port (CONTRACTS-redis.md §1).
pub const REDIS_DEFAULT_PORT: u16 = 6379;

/// Connections in one `data_connections`; more set `cut` (CONTRACTS-13.md
/// 3.2).
pub const DATA_CONNECTIONS_MAX: usize = 50;

/// Env files that the finder reads in one workspace (CONTRACTS-13.md 2.1).
pub const DATA_ENV_FILES_MAX: usize = 50;

/// SQLite files that the finder keeps in one workspace (CONTRACTS-13.md 2.1).
pub const DATA_SQLITE_FILES_MAX: usize = 50;

/// Tables, views and materialized views in one `data_schema`
/// (CONTRACTS-13.md 3.5).
pub const DATA_SCHEMA_OBJECTS_MAX: usize = 5_000;

/// Inclusive percentage for missing and null findings in a loaded JSON sample (CONTRACTS-13.md §1).
pub const DATA_FINDING_PERCENT: usize = 10;

/// Encoded connections, namespaces, structure or rows of one answer (768
/// KiB, as `SEARCH_RESULT_BYTES`): it fits in a message frame
/// (CONTRACTS-13.md 3.1 rule 7).
pub const DATA_RESULT_BYTES: usize = 786_432;

/// Rows of one `read_data_rows` page (CONTRACTS-13.md 3.7).
pub const DATA_PAGE_ROWS: usize = 200;

/// Rows of one console result (CONTRACTS-13.md 3.8).
pub const DATA_QUERY_ROWS_MAX: usize = 1_000;
/// Characters of the local key separator (CONTRACTS-preview-display.md).
pub const REDIS_SEPARATOR_MAX: usize = 3;
/// Matches counted by Find in a loaded preview (CONTRACTS-preview-display.md).
pub const DATA_PREVIEW_MATCHES_MAX: usize = 10_000;

/// Visual comparison of plan and actual rows per loop (CONTRACTS-13.md).
pub const DATA_PLAN_ESTIMATE_FACTOR: usize = 4;

/// The text of one cell in a page or a console result, cut at a character
/// boundary (CONTRACTS-13.md 3.11).
pub const DATA_CELL_MAX_BYTES: usize = 4_096;

/// The text of one cell read with `read_data_cell` (CONTRACTS-13.md 3.9).
pub const DATA_CELL_FULL_MAX_BYTES: usize = 524_288;

/// One console statement, after trimming (CONTRACTS-13.md 3.8).
pub const DATA_SQL_MAX_BYTES: usize = 65_536;

/// Filters of one `read_data_rows` (CONTRACTS-13.md 3.7 rule 3).
pub const DATA_FILTERS_MAX: usize = 10;

/// The value of one filter (CONTRACTS-13.md 3.7 rule 3).
pub const DATA_FILTER_VALUE_MAX_BYTES: usize = 1_024;

/// Opening one session (CONTRACTS-13.md 3.3).
pub const DATA_CONNECT_TIMEOUT: Duration = Duration::from_secs(10);

/// One statement (from `docs/TODO.md` 12.3, CONTRACTS-13.md 3.3).
pub const DATA_QUERY_TIMEOUT: Duration = Duration::from_secs(30);

/// A session with no command is closed (CONTRACTS-13.md 3.3).
pub const DATA_IDLE_CLOSE: Duration = Duration::from_secs(300);

/// SQLite waits this long for a writer's lock (CONTRACTS-13.md 3.3).
pub const DATA_SQLITE_BUSY_TIMEOUT: Duration = Duration::from_secs(2);
/// A start longer than this logs one WARN line naming its slowest step
/// (CONTRACTS-12.md section 5).
pub const START_SLOW_WARN: Duration = Duration::from_secs(15);

/// A start longer than this: the app names its cause (CONTRACTS-12.md 8.6).
pub const START_CAUSE_AFTER: Duration = Duration::from_secs(10);

/// The time of the slowest step takes the accent color above this
/// (CONTRACTS-12.md 8.3).
pub const START_SLOWEST_ACCENT_AFTER: Duration = Duration::from_secs(2);

/// At most one transient `start_steps` of a chat in this time
/// (CONTRACTS-12.md 2.3).
pub const START_STEPS_EVERY: Duration = Duration::from_millis(250);

/// How often the engine reads what Claude added to its debug file during a
/// start (CONTRACTS-12.md 2.4).
pub const DEBUG_FILE_POLL: Duration = Duration::from_millis(200);

/// Claude debug files kept for each chat (CONTRACTS-12.md section 3).
pub const DEBUG_FILES_KEPT: usize = 3;

/// What the engine reads of one debug file during a start (4 MiB).
pub const DEBUG_FILE_READ_MAX_BYTES: u64 = 4_194_304;

/// Children of one step of a start; more are not sent.
pub const START_CHILDREN_MAX: usize = 200;

/// `name` and `detail` of a child of a step, each, in UTF-8 bytes.
pub const START_CHILD_TEXT_MAX_BYTES: usize = 200;

/// Starts in one `chat_starts` (`list_chat_starts`).
pub const CHAT_STARTS_LIST_MAX: usize = 500;

/// The inventory session waits this long for no `pending` server
/// (CONTRACTS-12.md 9.1).
pub const INVENTORY_WAIT: Duration = Duration::from_secs(30);

/// An inventory session with no command for this long ends (9.1).
pub const INVENTORY_IDLE: Duration = Duration::from_secs(300);

/// Inventory sessions at once on a host (9.1).
pub const INVENTORY_SESSIONS_MAX: usize = 2;

/// An inventory is read again after this (9.2).
pub const INVENTORY_FRESH: Duration = Duration::from_secs(600);

/// Items of each list of an `AgentInventory` (9.2).
pub const INVENTORY_ITEMS_MAX: usize = 1_000;

/// A sign-in flow of an agent's server lives this long (9.3).
pub const AGENT_SIGN_IN_WAIT: Duration = Duration::from_secs(600);

/// A log file written in this time is `writing` (CONTRACTS-12.md 10.2).
pub const LOG_WRITING_WINDOW: Duration = Duration::from_secs(60);

/// One `read_log_file`, in bytes (1 MiB).
pub const LOG_READ_MAX_BYTES: usize = 1_048_576;

/// How often the engine applies the retention of the logs (10.3).
pub const LOG_SWEEP_EVERY: Duration = Duration::from_secs(3_600);

/// The default limit of the engine's log, in MB (10.1).
pub const ENGINE_LOG_KEEP_MB: u32 = 50;

/// The default age of a Claude debug file, in days (10.1).
pub const DEBUG_KEEP_DAYS: u32 = 14;

/// The most the app reads of one log file into its viewer: the last 16 MiB
/// of the size of the first answer (CONTRACTS-12.md 10.5).
pub const LOG_VIEW_MAX_BYTES: u64 = 16_777_216;

/// How often the inventory session asks `mcp_status` while a server is
/// `pending` (CONTRACTS-12.md 9.1).
pub const INVENTORY_STATUS_EVERY: Duration = Duration::from_secs(1);

// Part 17 (CONTRACTS-17.md 1): the steps of long commands, and waits that say why.

/// At most one `command_steps` of a command in this time; the latest state is
/// always sent at the end of each period (CONTRACTS-17.md 3.2).
pub const COMMAND_STEPS_EVERY: Duration = Duration::from_millis(250);

/// `detail` of one `CommandStep`, in bytes (CONTRACTS-17.md 3.2).
pub const COMMAND_STEP_DETAIL_MAX_BYTES: usize = 200;

/// The cause of a git failure given to the app (the last line of git's
/// stderr), in bytes, cut at a character boundary (CONTRACTS-17.md 2.2).
pub const GIT_CAUSE_MAX_BYTES: usize = 300;

/// A wait of the app with no answer yet says what it waits for at once, and
/// adds how long and why after this time (CONTRACTS-17.md 2.3).
pub const SLOW_HINT_AFTER: Duration = Duration::from_secs(5);

// Part 17, wave 2 (CONTRACTS-17.md 6.2): where each workspace is, and its tests.

/// At most one `workspace_progress_upserted` of a workspace in this time;
/// the latest state is always sent at the end of each period.
pub const PROGRESS_EVERY: Duration = Duration::from_secs(1);

/// An Idle workspace shows amber after this time since `idle_since_ms`.
pub const IDLE_AMBER_AFTER: Duration = Duration::from_secs(3_600);

/// `.context/review.json`, in bytes; a bigger file is read as no items.
pub const REVIEW_FILE_MAX_BYTES: u64 = 65_536;

/// Test items read from one file; the rest are dropped.
pub const TEST_ITEMS_MAX: usize = 20;

/// `title`, `url`, `expect` and each step of a test item, each, in bytes.
pub const TEST_TEXT_MAX_BYTES: usize = 500;

/// The owner's note with "Does not work", in bytes.
pub const TEST_NOTE_MAX_BYTES: usize = 4_000;

/// "Later" hides a test item from "Needs you" this long.
pub const TEST_LATER_FOR: Duration = Duration::from_secs(43_200);

/// E4533. A confirmed test answer may return to Needs you within this interval.
pub const TEST_REOPEN_FOR: Duration = Duration::from_secs(604_800);

// ------------------------------------------ fix wave "net" (25 Nov 2026)

/// The pause of a listener after a connection that it could not take, for
/// example when the engine has no file handle left: it goes on accepting
/// after it, and does not spin.
pub const ACCEPT_RETRY_WAIT: Duration = Duration::from_millis(100);

// Fix wave, brief "chats".

/// A line of a secret with line breaks (a PEM key) shorter than this is not
/// hidden on its own in `stderr.log`: it would hide ordinary text.
pub const MCP_SECRET_LINE_MIN_BYTES: usize = 8;

// ---- Fix wave "work" (25 Nov 2026).

/// The most that `tools::run_to_vec` reads of the output of one tool that
/// is read whole (a list of refs or of tracked paths): about a million ref
/// names. Past it the run fails: a list is never cut.
pub const TOOL_WHOLE_OUTPUT_MAX_BYTES: usize = 64 * 1024 * 1024;

/// A log of the engine is judged with this many bytes of the file on each
/// side of the chunk that `read_log_file` sends: a token cut by the edge of
/// the chunk is still masked whole.
pub const LOG_MASK_CONTEXT_BYTES: usize = 16 * 1024;

// ------------------- the Vault, bookmarks from X, Build it (CONTRACTS-18.md 1)
// Each is also in `Limits.swift`.

/// `name` of a key of the owner's in the Vault, in UTF-8 bytes.
pub const VAULT_NAME_MAX_BYTES: usize = 64;

/// `value` of any key of the Vault, in UTF-8 bytes.
pub const VAULT_VALUE_MAX_BYTES: usize = 8_192;

/// Shorter values hide every Unicode scalar (CONTRACTS-18 §2.2).
pub const VAULT_MASK_MIN_CHARS: usize = 16;

/// Keys of the owner's in the Vault, the built-in rows not counted.
pub const VAULT_KEYS_MAX: usize = 100;

/// The loopback port of the Mac app during a sign-in to X. The callback is
/// `http://127.0.0.1:47615/x/callback`, which the owner registers in his X
/// app (CONTRACTS-18.md 3.1).
pub const X_LOGIN_PORT: u16 = 47_615;

/// A sign-in to X that was begun and not finished is forgotten after this.
pub const X_LOGIN_WAIT: Duration = Duration::from_secs(600);

/// `max_results` of the first sync, when the host holds no post.
pub const X_FIRST_PAGE: u32 = 100;

/// The longest one sync runs; what was read by then is kept.
pub const X_SYNC_WAIT: Duration = Duration::from_secs(120);

/// The JSON kept for one post; above it, `includes` is cut to the post's
/// own author and media (CONTRACTS-18.md 4.2).
pub const X_POST_JSON_MAX_BYTES: usize = 262_144;

/// The posts of one `list_x_posts` answer, their JSON counted.
pub const X_POST_LIST_BYTES: usize = 786_432;

/// The owner's category of a post from X, in UTF-8 bytes (CONTRACTS-18.md 11.3).
pub const X_CATEGORY_MAX_BYTES: usize = 64;

/// One downloaded photo or video (512 MiB); a larger one is `too_large`.
pub const X_MEDIA_MAX_BYTES: u64 = 536_870_912;

/// `data` of one `read_x_media` answer (896 KiB).
pub const X_MEDIA_CHUNK: usize = 917_504;

/// `note` of `start_build`, in UTF-8 bytes.
pub const BUILD_NOTE_MAX_BYTES: usize = 8_192;

/// How long a Build it waits for its workspace to be ready.
pub const BUILD_READY_WAIT: Duration = Duration::from_secs(600);

/// Asks in one `list_asks` answer, newest first.
pub const ASKS_LIST_MAX: usize = 500;

// ------------------------------------------------------------------ part 19
// A server Mac that comes back by itself (CONTRACTS-8.md section 19).

/// A process of the system that uses at least this share of one CPU, in
/// percent, is hot (docs/TODO.md 79.2).
pub const HOT_PROCESS_CPU_PERCENT: u64 = 90;

/// A process of the system hot for this long is a problem: "Restart this
/// Mac" (79.2).
pub const HOT_PROCESS_FOR: Duration = Duration::from_secs(3_600);

/// The health says how long a process was hot in weeks from this long on
/// ("18 weeks"), in days from `HOT_IN_DAYS_FROM` ("12 days"), in hours from
/// `HOT_IN_HOURS_FROM` ("3 hours"), and "over an hour" below that (79.2).
pub const HOT_IN_WEEKS_FROM: Duration = Duration::from_secs(14 * 86_400);

/// See `HOT_IN_WEEKS_FROM`.
pub const HOT_IN_DAYS_FROM: Duration = Duration::from_secs(2 * 86_400);

/// See `HOT_IN_WEEKS_FROM`.
pub const HOT_IN_HOURS_FROM: Duration = Duration::from_secs(2 * 3_600);

/// A process run by a user below this ID is a process of the system: macOS
/// gives its daemons IDs below it, and its people 501 and up.
pub const SYSTEM_UID_BELOW: u32 = 500;

/// How often the engine samples the processes of its machine for the hot
/// rule. The rule keeps only the last sample and the start of each hot run.
pub const HOT_SAMPLE_EVERY: Duration = Duration::from_secs(180);

/// The Month range of machine load, retained only while this engine runs.
pub const MACHINE_LOAD_HISTORY: Duration = Duration::from_secs(30 * 86_400);

/// A start of the agent this long or longer is a warning: a start fails at
/// `AGENT_INIT_WAIT` (79.2).
pub const START_NEAR_LIMIT: Duration = Duration::from_secs(30);

/// The newest starts that the health reads (79.2).
pub const HEALTH_STARTS_READ: usize = 50;

/// One run of `sysctl`, `ps`, `pmset`, `fdesetup` or `defaults` for the
/// health and the restart.
pub const MACHINE_READ_TIMEOUT: Duration = Duration::from_secs(10);

/// The run of `osascript` that asks loginwindow to restart (79.4): it ends
/// when loginwindow answered the Apple event, which takes longer than a read
/// on a Mac that is slow to answer.
pub const RESTART_SEND_TIMEOUT: Duration = Duration::from_secs(60);

/// How often the engine looks whether work runs, for "Keep this Mac awake"
/// (docs/TODO.md section 2, note 51).
pub const KEEP_AWAKE_CHECK_EVERY: Duration = Duration::from_secs(30);

/// A Mac whose engine still runs this long after macOS was asked to
/// restart did not restart: an app stopped it (79.4).
pub const RESTART_STALL: Duration = Duration::from_secs(300);

/// The app says a Mac that restarts did not come back after this (client
/// only, 79.4).
pub const RESTART_BACK_WAIT: Duration = Duration::from_secs(600);

// ------------------------- to-do 24, the retries (CONTRACTS-3.md 5.11)
// `RETRY_SHOW_DELAY`, `RETRY_SHOW_ATTEMPT` and `RETRY_BANNER_CHATS` are the
// app's: they are also in `Limits.swift`, and no engine code reads them.

/// `CLAUDE_CODE_MAX_RETRIES` of a Claude process, unless the variables of
/// the workspace set it: the most that Claude Code takes (it cuts a larger
/// value to 15).
pub const CLAUDE_MAX_RETRIES: u32 = 15;

/// The app shows the retry line of a try whose wait is at least this, so a
/// retry that works in a second does not flash (client too).
pub const RETRY_SHOW_DELAY: Duration = Duration::from_secs(3);

/// The app shows the retry line from this try on, whatever the wait
/// (client too).
pub const RETRY_SHOW_ATTEMPT: u32 = 2;

/// Chats of all hosts that show the retry line at once, from which the
/// window shows one line at its top (client too).
pub const RETRY_BANNER_CHATS: usize = 2;

/// The most of `error` and of `message` in `Chat.retry`, in bytes, cut at a
/// character: every `chat_upserted` and list carries it. The stored
/// `api_retry` keeps its text, up to `EVENT_TEXT_MAX_BYTES` (5.11 rule 5).
pub const CHAT_RETRY_TEXT_MAX_BYTES: usize = 512;

// ------------------------- part 20, the speed of the tailnet (CONTRACTS-8.md 20.5)

/// The most zero bytes of one `speed_probe` or `speed_echo` (client too: an
/// app never echoes more).
pub const SPEED_CHUNK_BYTES: usize = 256 * 1024;

/// A burst of probes this long gives the speed of its way; a shorter one is
/// followed by one 4 times larger.
pub const SPEED_BURST_MIN: Duration = Duration::from_secs(1);

/// The largest burst of one way. A burst stops growing once it takes
/// `SPEED_BURST_MIN`, so this matters only above about 2 Gbit/s; the data
/// of a test grows with the speed of the link.
pub const SPEED_BURST_MAX_BYTES: usize = 512 * 1024 * 1024;

/// The most probes of a burst that are out at once, waiting for their echo:
/// what a burst holds in the queues of the host and of the app (16 MiB).
pub const SPEED_WINDOW_CHUNKS: usize = 64;

/// The round trip, the download or the upload of one test stops the test
/// when it has not ended after this.
pub const SPEED_WAY_TIMEOUT: Duration = Duration::from_secs(20);

/// Empty probes sent one after the other for the round trip of the app's
/// connection; the shortest counts.
pub const SPEED_RTT_PROBES: u32 = 3;

/// `tailscale ping --c`: it stops earlier when it finds a direct path.
pub const SPEED_PINGS: u32 = 5;

/// The whole run of `tailscale ping`.
pub const SPEED_PING_TIMEOUT: Duration = Duration::from_secs(15);

// ------------------------- part 24, the host updates itself (CONTRACTS-24.md section 4)

/// After the start of a host's engine, before its first look for a release.
pub const UPDATE_FIRST_LOOK: Duration = Duration::from_secs(120);

/// Between two looks for a release. GitHub answers 60 looks an hour from one
/// address with no token.
pub const UPDATE_LOOK_EVERY: Duration = Duration::from_secs(600);

/// One look at GitHub for the newest release.
pub const UPDATE_LOOK_TIMEOUT: Duration = Duration::from_secs(30);

/// The download of one file of a release.
pub const UPDATE_DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(600);

/// The largest file of a release that the host downloads.
pub const UPDATE_DOWNLOAD_MAX_BYTES: u64 = 256 * 1024 * 1024;

/// A lock of `bastion update` older than this belongs to a run that died.
pub const UPDATE_LOCK_STALE: Duration = Duration::from_secs(1800);

// ------------------------- part 26, Phone Bridge (CONTRACTS-26.md section 3)

/// The name of a phone in Phone Bridge, in characters.
pub const PHONE_NAME_MAX: usize = 40;

/// Registered phones per host.
pub const PHONES_MAX: usize = 8;

/// Enabled capability tags per phone.
pub const PHONE_CAPABILITIES_MAX: usize = 32;

/// In-flight queries waiting on one phone at once.
pub const PHONE_PENDING_MAX: usize = 8;

/// Maximum UTF-8 bytes of `params_json` in a `PhoneQueryRequest`.
pub const PHONE_PARAMS_MAX_BYTES: usize = 16_384;

/// Maximum UTF-8 bytes of `data_json` in a `PhoneQueryResult`.
pub const PHONE_RESULT_MAX_BYTES: usize = 262_144;

/// Maximum bytes of `image_jpeg` in a `PhoneQueryResult` (512 KiB; fits with
/// `data_json` inside `MAX_MESSAGE_FRAME`).
pub const PHONE_IMAGE_MAX_BYTES: usize = 524_288;

/// Default time limit of a `phone` tool call.
pub const PHONE_QUERY_DEFAULT_TIMEOUT: Duration = Duration::from_secs(30);

/// Longest time limit of a `phone` tool call.
pub const PHONE_QUERY_MAX_TIMEOUT: Duration = Duration::from_secs(120);

// ------------------------- part 30, Chief (CONTRACTS-30.md 2.5)

/// A held action of Chief runs this long after Chief asked for it, unless
/// the owner undoes it (5.2 step 2). The Swift copy is `chiefUndoWait`.
pub const CHIEF_UNDO_WAIT: Duration = Duration::from_secs(5);

/// The most bytes of the text of an action: a message, or a first prompt.
pub const CHIEF_TEXT_MAX_BYTES: usize = 32_768;

/// The most bytes of the answer of a tool of Chief, cut at a character
/// border with "… cut" on its own last line (section 5).
pub const CHIEF_READ_MAX_BYTES: usize = 49_152;

/// The turns that `read_chat` answers when Chief names no count (5.1).
pub const CHIEF_READ_TURNS: usize = 10;

/// The most turns that `read_chat` answers.
pub const CHIEF_READ_TURNS_MAX: usize = 50;

/// The most items of Chief that wait for the owner (section 7 rule 4).
pub const CHIEF_ITEMS_OPEN_MAX: usize = 100;
/// Newest persisted answers in a manual check (CONTRACTS-chief-answers).
pub const CHIEF_ANSWERS_MAX: usize = CHIEF_ITEMS_OPEN_MAX;
/// One local day including the autumn clock change.
pub const CHIEF_ANSWER_WINDOW: Duration = Duration::from_secs(25 * 3_600);

/// The most drafts that wait for the owner's Send (5.2 step 8).
pub const CHIEF_DRAFTS_MAX: usize = 50;

/// Lines of a wake that come this close to each other go in one wake
/// (section 6).
pub const CHIEF_WAKE_QUIET: Duration = Duration::from_secs(3);

/// The most bytes of the last answer of a chat in a wake and in
/// `read_workspace`.
pub const CHIEF_WAKE_ANSWER_BYTES: usize = 4_000;

/// The most lines that wait for one thread: the oldest are dropped, with a
/// first line that counts them (section 6).
pub const CHIEF_WAKE_LINES_MAX: usize = 50;

/// After this many messages of Chief that ran in one workspace with no
/// prompt of the owner there, `send` is refused (section 3 rule 7).
pub const CHIEF_STEER_SENDS_MAX: usize = 30;

/// The most choices of one `ask_owner` (section 7).
pub const CHIEF_CHOICES_MAX: usize = 6;

/// A visible Chief choice must be stable before accepting input (part 30 §10.4).
pub const CHIEF_ANSWER_ARM_DELAY: Duration = Duration::from_millis(800);

/// The voice agent's `ask_chief` waits this long for the end of the turn
/// (section 9).
pub const CHIEF_ASK_WAIT: Duration = Duration::from_secs(60);

/// A question of an agent that Chief may answer and that still waits this
/// long after it was asked notifies the phone as any question does: Chief
/// is stuck, at a limit, or gone (section 7 rule 6).
pub const CHIEF_QUESTION_WAIT: Duration = Duration::from_secs(600);

/// The most bytes of Chief's answer that `ask_chief` gives the voice agent.
pub const CHIEF_ASK_ANSWER_BYTES: usize = 1_500;

/// The most bytes of the owner's own lines of a talk that a message of
/// `ask_chief` holds, the newest kept (2.1, section 9).
pub const CHIEF_VOICE_WORDS_BYTES: usize = 4_000;

/// The most lanes of a plan (8.3 rule 1).
pub const PLAN_LANES_MAX: usize = 12;

/// The most tasks of a plan.
pub const PLAN_TASKS_MAX: usize = 40;

/// The most tasks of a lane that is a queue.
pub const PLAN_QUEUE_TASKS_MAX: usize = 8;

/// The lanes of all plans of the host that run at once (8.5).
pub const PLAN_LANES_AT_ONCE: usize = 3;

/// The rounds of a review step with no "merge" before its lane fails (8.6).
pub const PLAN_REVIEW_ROUNDS: u32 = 3;

/// A lane waits while its account is at or past this much of its week, in
/// percent (8.5).
pub const PLAN_WEEK_FULL_PERCENT: u32 = 97;

/// The most plans that `list_plans` answers, newest first.
pub const PLANS_LIST_MAX: usize = 50;

/// A lane that waits for the weekly limit of its account is stepped again
/// after this, even with no event (8.5).
pub const PLAN_RECHECK: Duration = Duration::from_secs(10 * 60);

/// The most entries that one read of the check of a review takes outside a
/// checkpoint: the untracked files above `CHECKPOINT_FILE_MAX_BYTES`, and
/// the files and folders under the folders that git does not go into (8.6
/// rule 6). Past it, the lane fails closed.
pub const PLAN_REVIEW_UNSEEN_MAX: usize = 20_000;

/// The most bytes that one read of the check of a review hashes outside a
/// checkpoint (2 GiB, 8.6 rule 6). Past it, the lane fails closed.
pub const PLAN_REVIEW_UNSEEN_BYTES_MAX: u64 = 2 * 1024 * 1024 * 1024;

/// The most bytes of an encoded plan (256 KiB).
pub const PLAN_BYTES_MAX: usize = 262_144;
