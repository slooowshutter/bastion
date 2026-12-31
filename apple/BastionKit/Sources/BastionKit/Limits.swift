import Foundation

/// Every number of CONTRACTS.md section 5 that the client needs. Code never
/// writes one of these numbers a second time. The Rust copy is
/// `engine/core/src/limits.rs`.
public enum Limits {
    /// Review payloads, CONTRACTS-6 §14 and the checkpoint skip list.
    public static let diffFilesMax = 2_000
    public static let diffListBytes = 786_432
    public static let diffFileMaxBytes = 524_288
    public static let checkpointSkippedMax = 200

    /// Rows per usage report, CONTRACTS-6 §14.
    public static let usageRowsMax = 5_000
    /// Optional longest waits before reset grace (CONTRACTS-reset-window).
    public static let resetShortWait: TimeInterval = 5 * 3_600
    public static let resetDayWait: TimeInterval = 24 * 3_600
    /// Encoded report budget shared with local commit history, CONTRACTS-6 §14.
    public static let usageReportBytes = 786_432
    /// Local workspace warning choices in percent (USAGE_WARN_PERCENTS).
    public static let usageWarnPercents = [75, 90, 95]
    public static let defaultUsageWarnPercent = usageWarnPercents[1]
    /// Distinct tools in the folded Agents monitor (MONITOR_TOOLS_SHOWN).
    public static let monitorToolsShown = 4

    /// Machine load reuses the hot process check of CONTRACTS-8 §19.
    public static let hotSampleEvery: TimeInterval = 180
    public static let machineLoadHistory: TimeInterval = 30 * 86_400

    /// Length of the terminal header.
    public static let headerLength = 16
    /// Largest terminal frame, header included (64 KiB).
    public static let maxTerminalFrame = 65_536
    /// Largest payload of a terminal frame.
    public static let maxTerminalPayload = maxTerminalFrame - headerLength
    /// Largest message frame, kind byte included, and largest record (1 MiB).
    public static let maxMessageFrame = 1_048_576
    /// A client drops input that waited longer than this, in seconds.
    public static let inputMaxAge: TimeInterval = 2
    /// A client sends a ping this often, in seconds.
    public static let pingInterval: TimeInterval = 10
    /// `welcome` must arrive this soon after `hello`, in seconds.
    public static let handshakeTimeout: TimeInterval = 10
    /// The pong of the wake probe must arrive this soon, in seconds.
    public static let probeTimeout: TimeInterval = 2
    /// Upper bound in seconds for a reviewed project check.
    public static let toolTimeout: TimeInterval = 120
    /// Waits before each new connection attempt, in seconds. The last one repeats.
    public static let reconnectDelays: [TimeInterval] = [0, 1, 2, 5]
    /// A connection that stayed ready this long starts the reconnect waits
    /// again from the first one, in seconds.
    public static let stableAfter: TimeInterval = 5
    /// Card A977. A host that refused the app with `UPDATE_REQUIRED` is tried
    /// again this often, in seconds: one connection attempt each time, until
    /// it connects or leaves the app. Its update needs nobody on this Mac;
    /// every other refusal waits for the owner.
    public static let updateRetry: TimeInterval = 60
    /// Terminal output that a connection read and that no view took yet, in
    /// bytes (4 MiB). Above it the connection stops reading its socket.
    public static let clientOutputHeldBytes = 4_194_304
    /// The app waits this long for the planned stop of its Local engine
    /// before it kills it, in seconds.
    public static let engineStopWait: TimeInterval = 12
    /// An engine looks for a Keeper that died this often, in seconds
    /// (`KEEPER_RETRY` of CONTRACTS-2.md section 10).
    public static let keeperRetry: TimeInterval = 1
    /// A swap of the Local engine that waits for a turn on This Mac is tried
    /// again this often, in seconds (CONTRACTS-25.md section 10).
    public static let localSwapRetry: TimeInterval = 60
    /// Scrollback of a terminal view in the app, in lines.
    public static let clientScrollbackLines = 50_000
    /// A terminal is at least this big and at most this big, in both directions.
    public static let minTerminalSize = 2
    public static let maxTerminalSize = 1_000
    /// A reset of a `session:` stream sends the newest turns of the chat, at
    /// most this many. Older events come with `read_events`
    /// (`SESSION_REPLAY_TURNS` of CONTRACTS-3.md section 12).
    public static let sessionReplayTurns = 20
    /// Encoded events per page, except a single larger event (READ_EVENTS_MAX_BYTES, CONTRACTS-3 §12).
    public static let readEventsMaxBytes = 786_432
    /// The data of one `upload_attachment`, in bytes (512 KiB,
    /// `UPLOAD_CHUNK_MAX_BYTES` of CONTRACTS-3.md section 12).
    public static let uploadChunkMaxBytes = 524_288
    /// One attached file, in bytes (32 MiB, `ATTACHMENT_MAX_BYTES` of
    /// CONTRACTS-3.md section 12).
    public static let attachmentMaxBytes = 33_554_432
    /// Text and attachment blocks together (PROMPT_BLOCKS_MAX, CONTRACTS-3 §12).
    public static let promptBlocksMax = 50
    /// The text of one prompt, all its text blocks together, in UTF-8
    /// bytes (512 KiB, `PROMPT_TEXT_MAX_BYTES` of CONTRACTS-3.md section 12).
    public static let promptTextMaxBytes = 524_288
    /// Engine TITLE_MAX_BYTES bounds a recorded reply line (CONTRACTS-chat-preview.md).
    public static let titleMaxBytes = 256
    /// Per text field of a recorded turn (PROMPT_PREVIEW_MAX_BYTES, CONTRACTS-3 §12).
    public static let promptPreviewMaxBytes = 4_096
    /// Maximum listening ports per workspace (PORTS_MAX, CONTRACTS-6 §11.1).
    public static let portsMax = 64
    /// Maximum command length in Unicode scalars (PORT_COMMAND_MAX_CHARS, CONTRACTS-6 §11.1).
    public static let portCommandMaxChars = 80
    /// The output of a tool call in an event, and the output that streams
    /// into a running tool call in the app, in UTF-8 bytes (256 KiB,
    /// `TOOL_OUTPUT_EVENT_MAX_BYTES` of CONTRACTS-3.md section 12). The
    /// start is kept.
    public static let toolOutputEventMaxBytes = 262_144
    /// Input of one tool call in an event, in UTF-8 bytes (CONTRACTS-3.md 5.6).
    public static let toolInputEventMaxBytes = 262_144
    /// A tool call title in Unicode scalars (`TOOL_TITLE_MAX`, CONTRACTS-3.md section 12).
    public static let toolTitleMax = 80
    /// A964's AgentsRequest.mostShown, in characters. SwiftUI lays out the
    /// entire request or tool detail at once, even inside a scroll view.
    public static let toolCallMostShown = 20_000
    /// Entries, encoded entry bytes per page, and the roots walk (CONTRACTS-6 §14).
    public static let fileListPage = 5_000
    public static let fileListPageBytes = 786_432
    public static let fileListMax = 200_000
    /// The data of one `read_file`, in bytes (512 KiB, `FILE_READ_MAX_BYTES`
    /// of CONTRACTS-6.md section 14). A bigger file opens read-only.
    public static let fileReadMaxBytes = 524_288

    /// Viewport and deadline for a static preview of a workspace artifact.
    public static let artifactPreviewWidth = 1_280
    public static let artifactPreviewHeight = 800
    public static let artifactPreviewTimeout = searchTimeout
    public static let artifactGridTwo = 640
    public static let artifactGridThree = 1_040

    /// The data of one `write_file`, in bytes (512 KiB,
    /// `FILE_WRITE_MAX_BYTES` of CONTRACTS-6.md section 14).
    public static let fileWriteMaxBytes = 524_288
    /// The app reads the revision of the open file this often, in seconds
    /// (`FILE_POLL_INTERVAL` of CONTRACTS-6.md section 14).
    public static let filePollInterval: TimeInterval = 3
    /// The app reads the file list and the diff this often while they are
    /// shown, in seconds (`LIST_POLL_INTERVAL` of CONTRACTS-6.md section 14).
    public static let listPollInterval: TimeInterval = 10
    /// Between two notifications of one chat, in seconds (`NOTIFY_MIN_GAP`
    /// of CONTRACTS-6.md section 14).
    public static let notifyMinGap: TimeInterval = 30
    /// Forwards of one app (`FORWARDS_MAX` of CONTRACTS-6.md section 14).
    public static let forwardsMax = 20
    /// Connections of one forward (`FORWARD_CONNECTIONS_MAX` of
    /// CONTRACTS-6.md section 14).
    public static let forwardConnectionsMax = 64
    /// One WebSocket message of a forward, in bytes (64 KiB,
    /// `FORWARD_CHUNK_BYTES` of CONTRACTS-6.md section 14).
    public static let forwardChunkBytes = 65_536
    /// The highest protocol version that this client speaks: `protocol` of
    /// `hello` (`PROTOCOL_VERSION` of CONTRACTS-7.md section 14).
    public static let protocolVersion: UInt32 = 2
    /// The lowest protocol version that this client speaks: `protocol_min`
    /// of a token `hello` (`PROTOCOL_VERSION_MIN` of CONTRACTS-7.md section 14).
    public static let protocolVersionMin: UInt32 = 1
    /// The path of the WebSocket on a host.
    public static let socketPath = "/v1/socket"
    /// The title of a pull request, in characters (`PR_TITLE_MAX` of
    /// CONTRACTS-6.md section 14).
    public static let prTitleMax = 256
    /// Pull requests in one GitHub listing (`PR_LIST_MAX`, CONTRACTS-6 §5.4).
    public static let prListMax = 200
    /// Raw GitHub timestamp including any fraction and time zone (`GITHUB_TIME_MAX_BYTES`).
    public static let githubTimeMaxBytes = 35
    /// The title of a workspace, in characters (`WORKSPACE_TITLE_MAX` of
    /// CONTRACTS-2.md section 10).
    public static let workspaceTitleMax = 60
    /// The name of a group of workspaces, and its glyph and its color, in characters (`WORKSPACE_GROUP_NAME_MAX` of
    /// CONTRACTS-2.md section 10).
    public static let workspaceGroupNameMax = 40
    /// Part 32 (CONTRACTS-32.md sections 7 and 10): the side of the image of a project that travels, in pixels
    /// (`PROJECT_ICON_SIDE`), and the smaller sides a Mac draws it at again when it weighs too much.
    public static let projectIconSides = [96, 64, 48]
    /// One image of a project, in bytes (`PROJECT_ICON_MAX_BYTES`).
    public static let projectIconMaxBytes = 16_384
    /// The body of a pull request, in bytes (64 KiB, `PR_BODY_MAX_BYTES` of
    /// CONTRACTS-6.md section 14).
    public static let prBodyMaxBytes = 65_536
    /// The path of the WebSocket of a forward on a host, before
    /// "/<workspace_id>/<port>" (CONTRACTS-6.md 11.2).
    public static let forwardPath = "/v1/fwd"
    /// A side of a forward closes after this long with no pong, in seconds
    /// (`PING_TIMEOUT` of CONTRACTS.md section 5).
    public static let pingTimeout: TimeInterval = 25
    /// Entries of the registry of agents (`AGENTS_MAX` of CONTRACTS-5.md
    /// section 20).
    public static let agentsMax = 32
    /// Characters of an `agent_id`, and of the ID of a model provider
    /// (`AGENT_ID_MAX` of CONTRACTS-5.md section 20).
    public static let agentIdMax = 32
    /// Characters of the name of an agent (`AGENT_NAME_MAX` of
    /// CONTRACTS-5.md section 20).
    public static let agentNameMax = 60
    /// Entries of the `command` of an agent (`AGENT_ARGS_MAX` of
    /// CONTRACTS-5.md section 20).
    public static let agentArgsMax = 32
    /// One entry of the `command` of an agent, in bytes (1 KiB,
    /// `AGENT_ARG_MAX_BYTES` of CONTRACTS-5.md section 20).
    public static let agentArgMaxBytes = 1_024
    /// Variables of one agent entry (`AGENT_ENV_MAX` of CONTRACTS-5.md
    /// section 20).
    public static let agentEnvMax = 32
    /// Characters of the name of a variable of an agent entry
    /// (`AGENT_ENV_NAME_MAX` of CONTRACTS-5.md section 20).
    public static let agentEnvNameMax = 128
    /// The value of a variable of an agent entry, in bytes (4 KiB,
    /// `AGENT_ENV_VALUE_MAX_BYTES` of CONTRACTS-5.md section 20).
    public static let agentEnvValueMaxBytes = 4_096
    /// Models of one model provider (`AGENT_MODELS_MAX` of CONTRACTS-5.md
    /// section 20).
    public static let agentModelsMax = 100
    /// Choices of one approval (`APPROVAL_CHOICES_MAX` of CONTRACTS-5.md
    /// section 20).
    public static let approvalChoicesMax = 8

    /// The longest model name of an agent entry, and the cut of a choice's
    /// label and ID (`EVENT_NAME_MAX_BYTES` of CONTRACTS-3.md section 12;
    /// CONTRACTS-5.md 17.1 and section 20).
    public static let eventNameMaxBytes = 512
    /// The start of one file in `read_project_config`, in bytes (8 KiB,
    /// `PROJECT_CONFIG_SHOW_BYTES` of CONTRACTS-5.md section 20).
    public static let projectConfigShowBytes = 8_192
    /// The version of `codex` that the contract suite ran on
    /// (`CODEX_TESTED_VERSION` of CONTRACTS-5.md section 20).
    public static let codexTestedVersion = "0.153.4"
    /// The version of `opencode` that the contract suite ran on
    /// (`OPENCODE_TESTED_VERSION` of CONTRACTS-5.md section 20).
    public static let opencodeTestedVersion = "1.18.28"

    // Part 4: CONTRACTS-4.md section 16, the names of section 22.2.

    /// The hub name before an agent adds its prefix (HUB_NAME_MAX).
    public static let hubNameMax = 50
    /// A server name, in characters (`MCP_SERVER_NAME_MAX`).
    public static let mcpServerNameMax = 24
    /// Texts of the command of a stdio server (`MCP_COMMAND_ARGS_MAX`).
    public static let mcpCommandArgsMax = 64
    /// One text of the command of a stdio server, in bytes
    /// (`MCP_COMMAND_ARG_MAX_BYTES`).
    public static let mcpCommandArgMaxBytes = 4_096
    /// Environment names of a stdio server (`MCP_ENV_MAX`).
    public static let mcpEnvMax = 32
    /// One environment name of a stdio server, in characters (`MCP_ENV_NAME_MAX`).
    public static let mcpEnvNameMax = 64
    /// The header name of an HTTP server with the login `HEADER`, in characters (`MCP_HEADER_NAME_MAX`).
    public static let mcpHeaderNameMax = 64
    /// The URL of an HTTP server, in bytes (`MCP_URL_MAX_BYTES`).
    public static let mcpUrlMaxBytes = 2_048
    /// One secret, in bytes (`SECRET_MAX_BYTES`).
    public static let secretMaxBytes = 16_384
    /// A login flow, and the catcher, in seconds (`OAUTH_LOGIN_WAIT`).
    public static let oauthLoginWait: TimeInterval = 600
    /// One request to the catcher, in bytes (`OAUTH_CATCHER_REQUEST_MAX_BYTES`).
    public static let oauthCatcherRequestMaxBytes = 16_384
    /// Card A971c. How long a connection to the catcher may take to send its request head, from its opening, in
    /// seconds (`OAUTH_CATCHER_IDLE`): a browser sends it at once.
    public static let oauthCatcherIdle: TimeInterval = 5
    /// Card A971c. The connections the catcher holds at once, and the callbacks that wait for the flow's state
    /// (`OAUTH_CATCHER_CONNECTIONS_MAX`): a browser opens one or two; any process of the Mac may connect.
    public static let oauthCatcherConnectionsMax = 8
    /// A description in the tools panel, in bytes (`TOOL_DESCRIPTION_SHOW_BYTES`).
    public static let toolDescriptionShowBytes = 512
    /// Sub-agents of one organization and family (`SUBAGENTS_MAX`).
    public static let subagentsMax = 16
    /// A sub-agent name, in characters (`SUBAGENT_NAME_MAX`).
    public static let subagentNameMax = 32
    /// The description of a sub-agent, in bytes (`SUBAGENT_DESCRIPTION_MAX_BYTES`).
    public static let subagentDescriptionMaxBytes = 1_024
    /// The prompt of a sub-agent, in bytes (`SUBAGENT_PROMPT_MAX_BYTES`).
    public static let subagentPromptMaxBytes = 6_144
    /// The model of a sub-agent, in bytes (`SUBAGENT_MODEL_MAX_BYTES`).
    public static let subagentModelMaxBytes = 128
    /// Tool names of a sub-agent (`SUBAGENT_TOOLS_MAX`).
    public static let subagentToolsMax = 64
    /// A device name, in characters (`DEVICE_NAME_MAX`).
    public static let deviceNameMax = 40
    /// A device command, in bytes (`DEVICE_COMMAND_MAX_BYTES`).
    public static let deviceCommandMaxBytes = 8_192
    /// The folder of a device command, in bytes (`DEVICE_CWD_MAX_BYTES`).
    public static let deviceCwdMaxBytes = 1_024
    /// The longest time limit of a device command, in seconds
    /// (`DEVICE_RUN_MAX_TIMEOUT`).
    public static let deviceRunMaxTimeout: TimeInterval = 600
    /// A device card waits, in seconds (`DEVICE_APPROVAL_WAIT`).
    public static let deviceApprovalWait: TimeInterval = 300
    /// The output of a device command, in bytes (`DEVICE_OUTPUT_MAX_BYTES`).
    public static let deviceOutputMaxBytes = 65_536
    /// Requests of one device that wait, and cards of one host (`DEVICE_PENDING_MAX`).
    public static let devicePendingMax = 4
    /// Added to the host's wait for a device answer; the app runs nothing
    /// with less time left, in seconds (`DEVICE_REPLY_MARGIN`).
    public static let deviceReplyMargin: TimeInterval = 15
    /// Allow list entries for one host (`DEVICE_ALLOW_MAX`).
    public static let deviceAllowMax = 200
    /// "Run once" and "Always" are disabled this long after a card shows, in
    /// seconds (`DEVICE_CARD_ARM`).
    public static let deviceCardArm: TimeInterval = 1

    // Part 7: CONTRACTS-7.md section 14, the names that a client needs.

    /// A nonce of the keyed handshake and of a pairing request, in bytes
    /// (`AUTH_NONCE_BYTES`).
    public static let authNonceBytes = 32
    /// A P-256 public key, SEC1 uncompressed, in bytes (`P256_PUBLIC_KEY_BYTES`).
    public static let p256PublicKeyBytes = 65
    /// A P-256 signature, `r ‖ s`, in bytes (`P256_SIGNATURE_BYTES`).
    public static let p256SignatureBytes = 64
    /// An HMAC-SHA256 of a pairing, in bytes (`PAIR_PROOF_BYTES`).
    public static let pairProofBytes = 32
    /// Characters of a pairing code (`PAIR_CODE_CHARS`).
    public static let pairCodeChars = 12
    /// The life of a pairing offer, and the longest wait of a phone, in
    /// seconds (`PAIR_OFFER_TTL`).
    public static let pairOfferTTL: TimeInterval = 600
    /// Addresses in `pair_pending` and `key_challenge` (`PAIR_ADDRESSES_MAX`).
    public static let pairAddressesMax = 8
    /// A pair link, in bytes (`PAIR_LINK_MAX_BYTES`).
    public static let pairLinkMaxBytes = 1_024
    /// No input on the Mac this long: its presence is not active, in seconds
    /// (`PRESENCE_IDLE`).
    public static let presenceIdle: TimeInterval = 120
    /// The connection of the phone lives on this long in the background, in
    /// seconds (`PHONE_BACKGROUND_KEEP`).
    public static let phoneBackgroundKeep: TimeInterval = 20
    /// The wait for `done` after an action of a notification, in seconds
    /// (`NOTIFY_ACTION_WAIT`).
    public static let notifyActionWait: TimeInterval = 25
    /// The phone watches a chat this long to learn its approval, in seconds
    /// (`NOTIFY_APPROVAL_WAIT`).
    public static let notifyApprovalWait: TimeInterval = 5
    /// The body of a local notification of an approval, in characters
    /// (`NOTIFY_APPROVAL_TEXT_MAX`).
    public static let notifyApprovalTextMax = 160
    /// Hour on the phone's local clock (CONTRACTS-morning-brief).
    public static let morningBriefHour = 8
    /// The largest zoom of a terminal on the phone (`TERMINAL_ZOOM_MAX`).
    public static let terminalZoomMax = 4
    /// The font size that "Fit to this phone" sizes for, in points
    /// (`PHONE_TERMINAL_FIT_FONT`).
    public static let phoneTerminalFitFont = 11
    /// The port of the stable engine, for a typed name or a link with no
    /// port (`PORT_STABLE`).
    public static let portStable = 7_433

    // Part 8: CONTRACTS-8.md section 12, the names that a client needs.

    /// `data` of one `move_read` or `move_write`, in bytes (`MOVE_CHUNK_BYTES`).
    public static let moveChunkBytes = 524_288
    /// The files of one package, shared folders included, in bytes
    /// (`MOVE_PACKAGE_MAX_BYTES`).
    public static let movePackageMaxBytes: UInt64 = 4_294_967_296

    // Search: CONTRACTS-9.md section 5. Each is also in `limits.rs`.

    /// A query of `search_files`, in UTF-8 bytes (`SEARCH_QUERY_MAX_BYTES`
    /// of CONTRACTS-9.md section 5).
    public static let searchQueryMaxBytes = 1_024
    /// Characters of a trimmed query before a search runs: a shorter one
    /// asks nothing and clears the list (`SEARCH_QUERY_MIN_CHARS` of
    /// CONTRACTS-9.md section 5).
    public static let searchQueryMinChars = 2
    /// Lines of one `search_results` (`SEARCH_LINES_MAX` of CONTRACTS-9.md
    /// section 5).
    public static let searchLinesMax = 500
    /// The text of one line in a result, in bytes (`SEARCH_LINE_MAX_BYTES`
    /// of CONTRACTS-9.md section 5).
    public static let searchLineMaxBytes = 1_000
    /// What of one line the engine scans for matches, in bytes
    /// (`SEARCH_LINE_SCAN_MAX_BYTES` of CONTRACTS-9.md section 5).
    public static let searchLineScanMaxBytes = 65_536
    /// Encoded `files` of one result, in bytes (768 KiB,
    /// `SEARCH_RESULT_BYTES` of CONTRACTS-9.md section 5).
    public static let searchResultBytes = 786_432
    /// Matching lines that the engine counts before the count stops
    /// (`SEARCH_COUNT_MAX` of CONTRACTS-9.md section 5).
    public static let searchCountMax = 50_000
    /// One search, in seconds (`SEARCH_TIMEOUT` of CONTRACTS-9.md section 5).
    public static let searchTimeout: TimeInterval = 10
    /// From the last key to the search, in seconds (`SEARCH_DEBOUNCE` of
    /// CONTRACTS-9.md section 5).
    public static let searchDebounce: TimeInterval = 0.25

    // Ideas and feedback: CONTRACTS-10.md section 1. Each is also in `limits.rs`.

    /// The `title` of an idea, in UTF-8 bytes, after the trim
    /// (`IDEA_TITLE_MAX_BYTES`).
    public static let ideaTitleMaxBytes = 300
    /// The `body` of an idea, and its `summary`, each, in UTF-8 bytes
    /// (`IDEA_TEXT_MAX_BYTES`).
    public static let ideaTextMaxBytes = 16_384
    /// The `transcript` of an idea, in UTF-8 bytes (`IDEA_TRANSCRIPT_MAX_BYTES`).
    public static let ideaTranscriptMaxBytes = 524_288
    /// Ideas in one `ideas` (`IDEA_LIST_MAX`).
    public static let ideaListMax = 1_000
    /// Encoded `ideas` of one `ideas`, in bytes (768 KiB, `IDEA_LIST_BYTES`).
    public static let ideaListBytes = 786_432

    // Weekly report bounds and UTC schedule (CONTRACTS-habits.md).
    public static let habitMax = 32
    public static let habitBriefLines = 6
    public static let habitHistory = 6
    public static let habitUpcoming = 5
    public static let habitEpochMs: UInt64 = 367_200_000
    public static let habitWeekMs: UInt64 = 604_800_000
    public static let habitCheckEvery: TimeInterval = 60
    public static let habitPastMs: UInt64 = 14_400_000
    public static let habitFutureMs: UInt64 = 28_800_000
    public static let habitBucketMs: UInt64 = 600_000
    public static let habitAxisMs: UInt64 = 7_200_000
    /// The `title` of a feedback, in UTF-8 bytes, after the trim
    /// (`FEEDBACK_TITLE_MAX_BYTES`).
    public static let feedbackTitleMaxBytes = 300
    /// The `details` of a feedback, in UTF-8 bytes (`FEEDBACK_DETAILS_MAX_BYTES`).
    public static let feedbackDetailsMaxBytes = 16_384
    /// Feedback from one chat in the last 60 minutes (`FEEDBACK_PER_HOUR`).
    public static let feedbackPerHour = 10
    /// Feedback in one `feedback_list` (`FEEDBACK_LIST_MAX`).
    public static let feedbackListMax = 500
    /// The call to ElevenLabs of `start_voice`, in seconds (`VOICE_START_TIMEOUT`).
    public static let voiceStartTimeout: TimeInterval = 10

    // The voice agent, version 2: CONTRACTS-11.md section 1. Each is also in
    // `limits.rs`.

    /// Talk's mono PCM sample rate and right Option tail (CONTRACTS-mac-talk.md).
    public static let talkSampleHz = 16_000
    public static let talkHoldTailMs = 1_200
    /// The `pcm` of one `talk_audio`, in bytes (`TALK_AUDIO_MAX_BYTES`).
    public static let talkAudioMaxBytes = 16_000
    /// Pieces of the agent's audio that wait for the phone (`TALK_AUDIO_QUEUE`).
    public static let talkAudioQueue = 64
    /// No `talk_audio` for this long ends the part, in seconds (`TALK_NO_AUDIO_END`).
    public static let talkNoAudioEnd: TimeInterval = 30
    /// The `text` of one line of a talk, in UTF-8 bytes (`TALK_LINE_MAX_BYTES`).
    public static let talkLineMaxBytes = 16_384
    /// Lines of one talk (`TALK_LINES_MAX`).
    public static let talkLinesMax = 4_000
    /// `first_line` of a talk in a list, in UTF-8 bytes (`TALK_FIRST_LINE_MAX_BYTES`).
    public static let talkFirstLineMaxBytes = 200
    /// Talks in one `talks` (`TALK_LIST_MAX`).
    public static let talkListMax = 500
    /// Encoded `talks` of one `talks`, in bytes (`TALK_LIST_BYTES`).
    public static let talkListBytes = 786_432
    /// The earlier lines that a resume gives the agent, in UTF-8 bytes
    /// (`TALK_RESUME_CONTEXT_BYTES`).
    public static let talkResumeContextBytes = 65_536
    /// After a part ends, when the host asks for its title and summary, in
    /// seconds from the end (`TALK_SUMMARY_WAITS`).
    public static let talkSummaryWaits: [TimeInterval] = [30, 120, 600]
    /// Part 28 (CONTRACTS-28.md 5): after ✓, how long the app waits for the
    /// last words of a dictation, in seconds. More than the host's waits
    /// (`DICTATION_DONE_WAIT`, `DICTATION_BATCH_WAIT`).
    public static let dictationEndWait: TimeInterval = 70
    /// `voice_name` of the voice settings, in UTF-8 bytes (`VOICE_NAME_MAX_BYTES`).
    public static let voiceNameMaxBytes = 100
    /// Voices in one `voices` (`VOICES_MAX`).
    public static let voicesMax = 100
    /// The voice when none is stored (`VOICE_DEFAULT_ID`).
    public static let voiceDefaultID = "56bWURjYFHyYyVf490Dp"
    /// The name of `voiceDefaultID` (`VOICE_DEFAULT_NAME`).
    public static let voiceDefaultName = "Emma"
    /// The music step when none is stored (`VOICE_DEFAULT_MUSIC`).
    public static let voiceDefaultMusic = "more"
    /// Credits left below which a refusal of ElevenLabs is said to be credits
    /// that ran out (`VOICE_CREDITS_LOW`).
    public static let voiceCreditsLow = 1_000

    // The database browser: CONTRACTS-13.md section 1. Each is also in
    // `limits.rs`, but `dataHistoryMax` (the app's only).

    /// Default port for a Redis URL with no explicit port (`REDIS_DEFAULT_PORT`).
    public static let redisDefaultPort = 6379

    /// Connections in one `data_connections` (`DATA_CONNECTIONS_MAX`).
    public static let dataConnectionsMax = 50
    /// Env files that the finder reads in one workspace (`DATA_ENV_FILES_MAX`).
    public static let dataEnvFilesMax = 50
    /// SQLite files that the finder keeps in one workspace
    /// (`DATA_SQLITE_FILES_MAX`).
    public static let dataSqliteFilesMax = 50
    /// Tables, views and materialized views in one `data_schema`
    /// (`DATA_SCHEMA_OBJECTS_MAX`).
    public static let dataSchemaObjectsMax = 5_000
    /// Inclusive percentage for missing and null findings in a loaded JSON sample (DATA_FINDING_PERCENT).
    public static let dataFindingPercent = 10
    /// Encoded connections, namespaces, structure or rows of one answer, in
    /// bytes (768 KiB, `DATA_RESULT_BYTES`).
    public static let dataResultBytes = 786_432
    /// Rows of one `read_data_rows` page: the next page asks `offset` plus
    /// this (`DATA_PAGE_ROWS`).
    public static let dataPageRows = 200
    /// Rows of one console result (`DATA_QUERY_ROWS_MAX`).
    public static let dataQueryRowsMax = 1_000
    public static let redisSeparatorMax = 3
    public static let dataPreviewMatchesMax = 10_000
    /// PostgreSQL row estimate warning factor (`DATA_PLAN_ESTIMATE_FACTOR`).
    public static let dataPlanEstimateFactor = 4
    /// The text of one cell in a page or a console result, in bytes
    /// (`DATA_CELL_MAX_BYTES`).
    public static let dataCellMaxBytes = 4_096
    /// The text of one cell read with `read_data_cell`, in bytes
    /// (`DATA_CELL_FULL_MAX_BYTES`).
    public static let dataCellFullMaxBytes = 524_288
    /// One console statement, in UTF-8 bytes after trimming
    /// (`DATA_SQL_MAX_BYTES`).
    public static let dataSqlMaxBytes = 65_536
    /// Filters of one `read_data_rows` (`DATA_FILTERS_MAX`).
    public static let dataFiltersMax = 10
    /// The value of one filter, in UTF-8 bytes (`DATA_FILTER_VALUE_MAX_BYTES`).
    public static let dataFilterValueMaxBytes = 1_024
    /// Opening one session, in seconds (`DATA_CONNECT_TIMEOUT`).
    public static let dataConnectTimeout: TimeInterval = 10
    /// One statement, in seconds (`DATA_QUERY_TIMEOUT`).
    public static let dataQueryTimeout: TimeInterval = 30
    /// A session with no command is closed, in seconds (`DATA_IDLE_CLOSE`).
    public static let dataIdleClose: TimeInterval = 300
    /// SQLite waits this long for a writer's lock, in seconds
    /// (`DATA_SQLITE_BUSY_TIMEOUT`).
    public static let dataSqliteBusyTimeout: TimeInterval = 2
    /// Console statements that the app keeps for each connection (app only,
    /// `DATA_HISTORY_MAX` of CONTRACTS-13.md section 1).
    public static let dataHistoryMax = 100

    /// `origin_url` of a `MoveManifest`, in bytes (`MOVE_ORIGIN_MAX_BYTES`).
    public static let moveOriginMaxBytes = 2_048
    /// A project, organization, account or GitHub login name, in characters
    /// (`NAME_MAX_CHARS`).
    public static let nameMaxChars = 64
    /// An SSH name, in characters (`SSH_NAME_MAX`).
    public static let sshNameMax = 253
    /// What is kept of the output of a tool, in bytes: the line limit of the
    /// machine tool (`TOOL_OUTPUT_MAX_BYTES`).
    public static let toolOutputMaxBytes = 65_536

    // Ideas on the iPhone, version 2: CONTRACTS-15.md section 1. The first
    // five are also in `limits.rs`; the last three are of the phone only.
    /// `data` of one `put_idea_photo`, in bytes (896 KiB, `IDEA_PHOTO_MAX_BYTES`).
    public static let ideaPhotoMaxBytes = 917_504
    /// The photos of one idea (`IDEA_PHOTOS_MAX`).
    public static let ideaPhotosMax = 10
    /// `width` and `height` of a photo, each, in pixels (`IDEA_PHOTO_MAX_EDGE`).
    public static let ideaPhotoMaxEdge = 4_096
    /// A photo that no saved idea lists is removed by the host after this,
    /// in seconds (7 days, `IDEA_PHOTO_UNPLACED`).
    public static let ideaPhotoUnplaced: TimeInterval = 7 * 24 * 60 * 60
    /// `url` of an idea, in UTF-8 bytes (`IDEA_URL_MAX_BYTES`).
    public static let ideaURLMaxBytes = 2_048
    /// The phone scales the long edge of a photo down to this, in pixels
    /// (`IDEA_PHOTO_EDGE`).
    public static let ideaPhotoEdge = 2_560
    /// The share extension waits this long for the host, from Save to the
    /// answer of `save_idea`, in seconds (`SHARE_SEND_TIMEOUT`).
    public static let shareSendTimeout: TimeInterval = 20
    /// The screenshot card of the app hides by itself after this, unless
    /// touched, in seconds (`SCREENSHOT_CARD_SHOWN`).
    public static let screenshotCardShown: TimeInterval = 8
    /// A start longer than this logs a WARN line, in seconds (`START_SLOW_WARN`).
    public static let startSlowWarn: TimeInterval = 15
    /// A start longer than this: the app names its cause, in seconds (`START_CAUSE_AFTER`).
    public static let startCauseAfter: TimeInterval = 10
    /// The slowest step's time takes the accent color above this, in seconds
    /// (`START_SLOWEST_ACCENT_AFTER`).
    public static let startSlowestAccentAfter: TimeInterval = 2
    /// At most one transient `start_steps` of a chat in this time, in seconds (`START_STEPS_EVERY`).
    public static let startStepsEvery: TimeInterval = 0.25
    /// Claude debug files kept for each chat (`DEBUG_FILES_KEPT`).
    public static let debugFilesKept = 3
    /// Children of one step of a start (`START_CHILDREN_MAX`).
    public static let startChildrenMax = 200
    /// `name` and `detail` of a child of a step, each, in bytes (`START_CHILD_TEXT_MAX_BYTES`).
    public static let startChildTextMaxBytes = 200
    /// Starts in one `chat_starts` (`CHAT_STARTS_LIST_MAX`).
    public static let chatStartsListMax = 500

    /// Maximum rows per agent inventory list (INVENTORY_ITEMS_MAX).
    public static let inventoryItemsMax = 1_000

    /// The inventory session waits this long for no pending server, in seconds (`INVENTORY_WAIT`).
    public static let inventoryWait: TimeInterval = 30
    /// A sign-in flow of an agent's server lives this long, in seconds (`AGENT_SIGN_IN_WAIT`).
    public static let agentSignInWait: TimeInterval = 600
    /// One `read_log_file`, in bytes (`LOG_READ_MAX_BYTES`).
    public static let logReadMaxBytes = 1_048_576
    /// The default limit of the engine's log, in MB (`ENGINE_LOG_KEEP_MB`).
    public static let engineLogKeepMB = 50
    /// The default age of a Claude debug file, in days (`DEBUG_KEEP_DAYS`).
    public static let debugKeepDays = 14
    /// The most the app reads of one log file into its viewer, in bytes: the
    /// last 16 MiB of the size of the first answer (`LOG_VIEW_MAX_BYTES`).
    public static let logViewMaxBytes: UInt64 = 16_777_216

    // Part 17 (CONTRACTS-17.md 1): the steps of long commands, and waits that say why.
    /// At most one `command_steps` of a command in this time, in seconds (`COMMAND_STEPS_EVERY`).
    public static let commandStepsEvery: TimeInterval = 0.25
    /// `detail` of one `CommandStep`, in bytes (`COMMAND_STEP_DETAIL_MAX_BYTES`).
    public static let commandStepDetailMaxBytes = 200
    /// A wait with no answer yet adds how long and why after this time, in seconds (`SLOW_HINT_AFTER`).
    public static let slowHintAfter: TimeInterval = 5

    // Part 17, wave 2 (CONTRACTS-17.md 6.2): where each workspace is, and its tests.
    /// At most one `workspace_progress_upserted` of a workspace in this time, in seconds (`PROGRESS_EVERY`).
    public static let progressEvery: TimeInterval = 1
    /// An Idle workspace shows amber after this time, in seconds (`IDLE_AMBER_AFTER`).
    public static let idleAmberAfter: TimeInterval = 3_600
    /// `.context/review.json`, in bytes (`REVIEW_FILE_MAX_BYTES`).
    public static let reviewFileMaxBytes = 65_536
    /// Test items read from one file (`TEST_ITEMS_MAX`).
    public static let testItemsMax = 20
    /// Each text of a test item, in bytes (`TEST_TEXT_MAX_BYTES`).
    public static let testTextMaxBytes = 500
    /// The owner's note with "Does not work", in bytes (`TEST_NOTE_MAX_BYTES`).
    public static let testNoteMaxBytes = 4_000
    /// "Later" hides a test item this long, in seconds (`TEST_LATER_FOR`).
    public static let testLaterFor: TimeInterval = 43_200
    /// A recent test answer can be reopened for this many seconds (TEST_REOPEN_FOR).
    public static let testReopenFor: TimeInterval = 604_800
    /// Newest Chief answers in a manual check (CHIEF_ANSWERS_MAX).
    public static let chiefReadTurnsMax = 50
    public static let chiefReadMaxBytes = 49_152
    public static let chiefAnswersMax = 100
    public static let chiefChoicesMax = 6
    public static let chiefTextMaxBytes = 32_768
    public static let chiefAnswerArmDelay: TimeInterval = 0.8
    /// One local calendar day including the autumn clock change (CHIEF_ANSWER_WINDOW).
    public static let chiefAnswerWindow: TimeInterval = 25 * 3_600

    // Fix wave, brief "kit" (25 Nov 2026).

    /// Commands of one connection that wait for their result, sent or not
    /// yet. The engine queues at most this many on a connection and closes
    /// it at one more (`COMMAND_QUEUE` of `engine/net/src/conn.rs`).
    public static let commandsWaitingMax = 256
    /// Chat items whose parsed Markdown a cache keeps. Above it the cache
    /// starts again: a longer chat parses some items again.
    public static let parsedChatItemsMax = 2_000

    // The Vault, bookmarks from X, Build it: CONTRACTS-18.md section 1. Each
    // is also in `limits.rs`.
    /// `name` of a key of the owner's in the Vault, in UTF-8 bytes (`VAULT_NAME_MAX_BYTES`).
    public static let vaultNameMaxBytes = 64
    /// `value` of any key of the Vault, in UTF-8 bytes (`VAULT_VALUE_MAX_BYTES`).
    public static let vaultValueMaxBytes = 8_192
    /// Shorter Vault values hide every Unicode scalar (`VAULT_MASK_MIN_CHARS`).
    public static let vaultMaskMinChars = 16
    /// Keys of the owner's in the Vault, the built-in rows not counted (`VAULT_KEYS_MAX`).
    public static let vaultKeysMax = 100
    /// The loopback port of the Mac app during a sign-in to X (`X_LOGIN_PORT`).
    /// The callback is `http://127.0.0.1:47615/x/callback`.
    public static let xLoginPort: UInt16 = 47_615
    /// A sign-in to X that was begun and not finished is forgotten after
    /// this, in seconds (`X_LOGIN_WAIT`).
    public static let xLoginWait: TimeInterval = 600
    /// `max_results` of the first sync, when the host holds no post (`X_FIRST_PAGE`).
    public static let xFirstPage = 100
    /// The longest one sync runs, in seconds (`X_SYNC_WAIT`).
    public static let xSyncWait: TimeInterval = 120
    /// The JSON kept for one post, in bytes (`X_POST_JSON_MAX_BYTES`).
    public static let xPostJSONMaxBytes = 262_144
    /// The posts of one `list_x_posts` answer, their JSON counted, in bytes (`X_POST_LIST_BYTES`).
    public static let xPostListBytes = 786_432
    /// The owner's category of a post from X, in UTF-8 bytes (`X_CATEGORY_MAX_BYTES`, CONTRACTS-18.md 11.3).
    public static let xCategoryMaxBytes = 64
    /// One downloaded photo or video, in bytes (512 MiB, `X_MEDIA_MAX_BYTES`).
    public static let xMediaMaxBytes: UInt64 = 536_870_912
    /// `data` of one `read_x_media` answer, in bytes (896 KiB, `X_MEDIA_CHUNK`).
    public static let xMediaChunk = 917_504
    /// `note` of `start_build`, in UTF-8 bytes (`BUILD_NOTE_MAX_BYTES`).
    public static let buildNoteMaxBytes = 8_192
    /// How long a Build it waits for its workspace to be ready, in seconds (`BUILD_READY_WAIT`).
    public static let buildReadyWait: TimeInterval = 600
    /// Asks in one `list_asks` answer, newest first (`ASKS_LIST_MAX`).
    public static let asksListMax = 500

    // Part 19 (CONTRACTS-8.md section 19): a server Mac that comes back by itself.

    /// "When idle": the most a restart waits for the turns that run, in seconds (`MACHINE_TURN_WAIT`).
    public static let machineTurnWait: TimeInterval = 600
    /// Between two looks at a restart under way (it waits for turns, or macOS was asked), in seconds (`MACHINE_TURN_STEP`).
    public static let machineTurnStep: TimeInterval = 5
    /// The app says a Mac that restarts did not come back after this, in seconds (`RESTART_BACK_WAIT`).
    public static let restartBackWait: TimeInterval = 600

    // Part 20 (CONTRACTS-8.md section 20): the speed of the tailnet.

    /// The most zero bytes that an app puts in one `speed_echo` (`SPEED_CHUNK_BYTES`).
    public static let speedChunkBytes = 262_144

    // To-do 24, the retries (CONTRACTS-3.md 5.11).

    /// The retry line shows for a try whose wait is at least this, in
    /// seconds (`RETRY_SHOW_DELAY`).
    public static let retryShowDelay: TimeInterval = 3
    /// The retry line shows from this try on, whatever the wait (`RETRY_SHOW_ATTEMPT`).
    public static let retryShowAttempt: UInt32 = 2
    /// Chats that show the retry line at once, from which the window shows
    /// one line at its top (`RETRY_BANNER_CHATS`).
    public static let retryBannerChats = 2
    /// The countdown of the retry line wakes this long after its second
    /// changes, in seconds (`RetryLine.nextTick`), so the text it reads then
    /// is the new one. Client only.
    public static let retryTickSlack: TimeInterval = 0.01

    // Part 26 (CONTRACTS-26.md section 3): Phone Bridge.

    /// The name of a phone in Phone Bridge, in characters (`PHONE_NAME_MAX`).
    public static let phoneNameMax = 40
    /// Enabled capability tags per phone (`PHONE_CAPABILITIES_MAX`).
    public static let phoneCapabilitiesMax = 32
    /// In-flight queries waiting on one phone at once (`PHONE_PENDING_MAX`).
    public static let phonePendingMax = 8
    /// Maximum UTF-8 bytes of `params_json` (`PHONE_PARAMS_MAX_BYTES`).
    public static let phoneParamsMaxBytes = 16_384
    /// Maximum UTF-8 bytes of `data_json` (`PHONE_RESULT_MAX_BYTES`).
    public static let phoneResultMaxBytes = 262_144
    /// Maximum bytes of `image_jpeg` (`PHONE_IMAGE_MAX_BYTES`).
    public static let phoneImageMaxBytes = 524_288
    /// Default time limit of a phone query, in seconds (`PHONE_QUERY_DEFAULT_TIMEOUT`).
    public static let phoneQueryDefaultTimeout: TimeInterval = 30
    /// Longest time limit of a phone query, in seconds (`PHONE_QUERY_MAX_TIMEOUT`).
    public static let phoneQueryMaxTimeout: TimeInterval = 120

    // Part 30 (CONTRACTS-30.md 2.5): Chief.

    /// A held action of Chief runs this long after it was asked, unless the
    /// owner undoes it, in seconds (`CHIEF_UNDO_WAIT`).
    public static let chiefUndoWait: TimeInterval = 5
    /// The strip above the message box shows a failed action of Chief for
    /// this long after it ended, in seconds ("of the last minute",
    /// CONTRACTS-30.md 10.3 rule 1). Client only.
    public static let chiefFailedShown: TimeInterval = 60
}
