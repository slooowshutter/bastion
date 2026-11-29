import Foundation

// Skeleton S5a. Sample data of part 5 for the tests and the fixture mode of
// the app cards A37 to A41: the registry of agents with their statuses, a
// Codex chat and an OpenCode chat, approvals of the three shapes, the
// `OUTPUT` channel of a tool call, a notice for each `action` of
// CONTRACTS-5.md 18.6, a `check_needed` result, a `project_config` answer
// and a model list. The same messages are golden frames in
// `tests/fixtures/frames/src/` (`host_resume_reset_host_agents`,
// `host_event_agent_*`, `host_result_agent_status`, `host_result_models`,
// `host_result_check_needed`, `host_result_project_config`,
// `host_session_*`), made by `scripts/gen-golden-frames.py`. They hold no secret and
// no path of a real machine. The model names are those of the recordings
// of 12 Nov 2026.

public enum AgentSamples {
    /// The name of the host of the samples.
    public static let hostName = "Home Mac"

    // MARK: - The registry

    /// The registry of the host, in its order: the three built-in entries
    /// of CONTRACTS-5.md 3.2 (`claude`, `codex`, `opencode`), then two that
    /// the owner added: `codex-local` (kind `CODEX`, the model provider
    /// `local` with two models) and `gemini` (a plain ACP agent with one
    /// variable).
    public static let agents: [BNAgent] = [
        agent("claude", .claude, "Claude Code", ["claude"], builtIn: true),
        agent("codex", .codex, "Codex", ["codex"], builtIn: true),
        agent("opencode", .acp, "OpenCode", ["opencode", "acp"], flavor: "opencode", builtIn: true),
        agent("codex-local", .codex, "Codex local", ["codex"], provider: ("local", ["qwen3-coder-next", "gpt-oss-120b"])),
        agent("gemini", .acp, "Gemini CLI", ["gemini", "--experimental-acp"], env: [("GEMINI_MODEL", "gemini-3-pro")]),
    ]

    /// The answer of `check_agent` for each agent of `agents`, by its ID,
    /// for the account "a":
    /// - `claude`: found, "2.1.322", not tested (the field is not shown
    ///   for Claude Code), login `UNKNOWN`;
    /// - `codex`: found, "0.153.4", tested, `LOGGED_OUT`;
    /// - `opencode`: found, "1.19.2", not tested, `UNKNOWN`;
    /// - `codex-local`: found, "0.153.4", tested, `UNKNOWN` (a model provider);
    /// - `gemini`: not found.
    public static let statuses: [String: BNAgentStatus] = [
        "claude": status("claude", found: true, version: "2.1.322", tested: false, login: .unknown),
        "codex": status("codex", found: true, version: "0.153.4", tested: true, login: .loggedOut),
        "opencode": status("opencode", found: true, version: "1.19.2", tested: false, login: .unknown),
        "codex-local": status("codex-local", found: true, version: "0.153.4", tested: true, login: .unknown),
        "gemini": status("gemini", found: false, version: "", tested: false, login: .unknown, hint: "Run gemini and choose Login with Google."),
    ]

    /// The snapshot of the `host` stream with `agents`, the two chats of
    /// the samples, and their workspace (`workspace`). The workspace is in
    /// the project `p-fitfight` of the fixture of the Mac app
    /// (`Fixture.swift`), which this snapshot does not repeat: the fixture
    /// mode (card A42) adds these lists to its own with no second copy.
    public static func snapshot() -> BNHostSnapshot {
        var snapshot = BNHostSnapshot()
        snapshot.workspaces = [workspace]
        snapshot.agents = agents
        snapshot.chats = [codexChat, openCodeChat]
        return snapshot
    }

    // MARK: - Two chats

    /// The workspace of the two chats.
    public static let workspaceID = "ws-standings"

    /// The workspace `workspaceID`: "standings" on the branch
    /// "marc/standings" of the project `p-fitfight`, ready, with the ports
    /// from 41030.
    public static let workspace: BNWorkspace = {
        var workspace = BNWorkspace()
        workspace.workspaceID = workspaceID
        workspace.projectID = "p-fitfight"
        workspace.name = "standings"
        workspace.branch = "marc/standings"
        workspace.state = .ready
        workspace.portBase = 41_030
        workspace.createdMs = 1_794_492_900_000
        return workspace
    }()

    /// A Codex chat with every capability of its kind (CONTRACTS-5.md 3.6):
    /// `images`, `model_list`, `effort`, `account`, `limits`. Account "a",
    /// the model `gpt-5.6-sol`, the effort `high`. It waits for an approval.
    public static let codexChat: BNChat = {
        var chat = BNChat()
        chat.chatID = "chat-codex"
        chat.workspaceID = workspaceID
        chat.agent = "codex"
        chat.account = "a"
        chat.title = "Commit the tie-break fix"
        chat.model = "gpt-5.6-sol"
        chat.effort = "high"
        chat.state = .requiresAction
        chat.pendingApprovals = 1
        chat.createdMs = 1_794_493_000_000
        chat.activeMs = 1_794_493_400_000
        chat.capabilities = ["images", "model_list", "effort", "account", "limits"]
        return chat
    }()

    /// An OpenCode chat after its handshake: `model_list` and `effort`
    /// (CONTRACTS-5.md 3.6). Account "a", the model of the recordings
    /// `opencode/deepseek-v4.1-flash-free`, no effort. It waits for an
    /// approval with choices.
    public static let openCodeChat: BNChat = {
        var chat = BNChat()
        chat.chatID = "chat-opencode"
        chat.workspaceID = workspaceID
        chat.agent = "opencode"
        chat.account = "a"
        chat.title = "Rename the badge"
        chat.model = "opencode/deepseek-v4.1-flash-free"
        chat.state = .requiresAction
        chat.pendingApprovals = 1
        chat.createdMs = 1_794_493_100_000
        chat.activeMs = 1_794_493_300_000
        chat.capabilities = ["model_list", "effort"]
        return chat
    }()

    /// The Codex chat as the reducer gives it. Turn `t1`: the prompt
    /// `prompt-p1`; the tool call `exec-1` (`npm test`), started by a stored
    /// `item_started` with the status `RUNNING`; the tool call `exec-2`
    /// (`git commit`) that waits for the approval `0:2`
    /// (`denyAndStopApproval`). The `OUTPUT` deltas of `exec-1` are not
    /// applied here: they are the rule of card A38. Apply `outputDeltas`
    /// to this state to see them.
    public static func codexState() -> ChatState {
        var state = ChatState()
        var reset = BNSessionReset()
        reset.chat = codexChat
        ChatStore.reset(&state, reset)
        var log = Log(turn: "t1")
        log.stored(.itemCompleted(completed(user("p1", "Commit the tie-break fix with a short message."))), item: "prompt-p1")
        log.stored(.sessionState(sessionState(.running)))
        var started = BNItemStarted()
        started.item = runningTest
        log.stored(.itemStarted(started), item: runningTest.itemID)
        log.stored(.itemCompleted(completed(commit)), item: commit.itemID)
        log.stored(.approvalRequested(denyAndStopApproval), item: commit.itemID)
        log.stored(.sessionState(sessionState(.requiresAction)))
        for event in log.events { ChatStore.apply(&state, event) }
        return state
    }

    /// The OpenCode chat as the reducer gives it. Turn `t1`: the prompt
    /// `prompt-p1`; the tool call `call-1` (`edit`, the kind `EDIT`,
    /// `PENDING`) that waits for the approval `0:0` (`choicesApproval`).
    public static func openCodeState() -> ChatState {
        var state = ChatState()
        var reset = BNSessionReset()
        reset.chat = openCodeChat
        ChatStore.reset(&state, reset)
        var log = Log(turn: "t1")
        log.stored(.itemCompleted(completed(user("p1", "Rename the tie badge to \"Shared place\"."))), item: "prompt-p1")
        log.stored(.sessionState(sessionState(.running)))
        var edit = tool("call-1", "edit", .edit, title: "web/components/TieBadge.tsx", input: choicesApproval.inputJson, status: .pending)
        log.stored(.itemCompleted(completed(edit)), item: edit.itemID)
        log.stored(.approvalRequested(choicesApproval), item: edit.itemID)
        edit.inputJson = ""
        edit.status = .awaitingApproval
        log.stored(.itemUpdated(updated(edit)), item: edit.itemID)
        log.stored(.sessionState(sessionState(.requiresAction)))
        for event in log.events { ChatStore.apply(&state, event) }
        return state
    }

    // MARK: - Approvals and the output of a tool call

    /// An approval of an ACP agent with choices (CONTRACTS-5.md 9.3), as
    /// OpenCode sends it: "Allow once" (`once`, `ALLOW_ONCE`), "Always
    /// allow" (`always`, `ALLOW_SESSION`), "Reject" (`reject`, `DENY`), in
    /// that order. `options` are the three kinds, each once.
    public static let choicesApproval: BNApprovalRequested = {
        var request = BNApprovalRequested()
        request.requestID = "0:0"
        request.toolName = "edit"
        request.title = "web/components/TieBadge.tsx"
        request.inputJson = #"{"filePath":"web/components/TieBadge.tsx","oldString":"Tie","newString":"Shared place"}"#
        request.options = [.allowOnce, .allowSession, .deny]
        request.choices = [
            choice("once", "Allow once", .allowOnce),
            choice("always", "Always allow", .allowSession),
            choice("reject", "Reject", .deny),
        ]
        return request
    }()

    /// An approval of Codex (CONTRACTS-5.md 9.2): a command that asks to
    /// leave the sandbox, with its reason in `description`; the options
    /// `ALLOW_ONCE`, `DENY`, `DENY_AND_STOP`; no choices.
    public static let denyAndStopApproval: BNApprovalRequested = {
        var request = BNApprovalRequested()
        request.requestID = "0:2"
        request.toolName = "shell"
        request.title = "git commit -m \"Fix the tie-break rank\""
        request.description_p = "May I access the linked Git worktree metadata to stage and commit note.txt?"
        request.inputJson = #"{"command":"git commit -m \"Fix the tie-break rank\"","cwd":"."}"#
        request.options = [.allowOnce, .deny, .denyAndStop]
        return request
    }()

    /// An approval of an ACP agent with no usable choice (CONTRACTS-5.md
    /// 9.3): no `choices`, and `options` is `DENY` alone. The card shows
    /// one button, "Deny".
    public static let noChoiceApproval: BNApprovalRequested = {
        var request = BNApprovalRequested()
        request.requestID = "0:5"
        request.toolName = "shell"
        request.title = "rm -rf build"
        request.inputJson = #"{"command":"rm -rf build"}"#
        request.options = [.deny]
        return request
    }()

    /// The tool call `exec-1` of `codexState` while it runs.
    public static let runningTest: BNItem = tool("exec-1", "shell", .execute, title: "npm test", input: #"{"command":"npm test"}"#, status: .running)

    /// Two transient `item_delta` events of the channel `OUTPUT` for
    /// `exec-1` (CONTRACTS-5.md 22, row 5.3/5.5): "PASS score-fight.test.ts\n"
    /// at offset 0, then "Tests: 15 passed\n" at offset 25.
    public static let outputDeltas: [BNAgentEvent] = {
        var events: [BNAgentEvent] = []
        var offset: UInt64 = 0
        for text in ["PASS score-fight.test.ts\n", "Tests: 15 passed\n"] {
            var delta = BNItemDelta()
            delta.channel = .output
            delta.text = text
            delta.offset = offset
            offset += UInt64(text.utf8.count)
            var event = BNAgentEvent()
            event.tsMs = start + 6_000
            event.turnID = "t1"
            event.itemID = "exec-1"
            event.itemDelta = delta
            events.append(event)
        }
        return events
    }()

    // MARK: - Notices

    /// One notice of the level `error` for each `action` of CONTRACTS-5.md
    /// 18.6, in the order of its table, and the `warning` of `nested_repo`,
    /// for an agent named "Codex" (or "OpenCode" where the cause is of
    /// OpenCode). Some actions have more than one notice: `manage_agents`
    /// (its two causes), `project_config` (a file and a folder), `retry`
    /// (no answer, and the hub that did not start), and `fix_on_host` (a
    /// folder above the project, at its place in the table, and a server
    /// named `bastion`, last).
    public static let notices: [BNNotice] = [
        notice(.error, "Codex is not installed on this host.", action: "install"),
        notice(.error, "Codex is not logged in on account a.", action: "login"),
        notice(.error, "Codex could not find the session of this chat.", action: "new_session"),
        notice(.error, "gpt-9 is not a model of Codex on this account.", action: "choose_model"),
        notice(.error, "This chat's agent is not in the list of agents.", action: "manage_agents"),
        notice(.error, "This agent speaks version 2 of ACP. Bastion speaks version 1.", action: "manage_agents"),
        notice(
            .error, "This workspace has config of Codex that can start programs outside the sandbox: .codex/config.toml, .codex/hooks.json.",
            action: "project_config", subject: ".codex/config.toml"),
        notice(
            .error, "This workspace has config of OpenCode that can start programs outside the sandbox: .opencode/.", action: "project_config",
            subject: ".opencode/"),
        notice(
            .error, "A folder above this project has config of OpenCode that can start programs: ../../.opencode. Remove it or empty it on the host, then press Retry.",
            action: "fix_on_host"),
        notice(.warning, "The agent made a git repository inside this workspace: vendor/scorer", action: "nested_repo", subject: "vendor/scorer"),
        notice(.error, "Codex does not answer.", action: "retry"),
        notice(.error, "The tools of Bastion did not start in this chat.", action: "retry"),
        notice(
            .error, "An MCP server of your Codex config is named bastion. Bastion needs that name. Rename it in the config of Codex.",
            action: "fix_on_host"),
    ]

    /// The notice of `project_config` with a file as `subject`, alone.
    public static var projectConfigNotice: BNNotice { notices[6] }

    // MARK: - Results of commands

    /// The result `check_needed` of `restore_checkpoint`: checkpoint 4,
    /// about 95 seconds.
    public static let checkNeeded: BNCheckNeeded = {
        var needed = BNCheckNeeded()
        needed.n = 4
        needed.estimatedMs = 95_000
        return needed
    }()

    /// The answer of `read_project_config` for Codex with two files:
    /// `.codex/config.toml` (not plain: it names an MCP server) and
    /// `.codex/hooks.json` (not plain), with a digest of 64 hex characters.
    public static let projectConfig: BNProjectConfig = {
        var config = BNProjectConfig()
        var toml = BNProjectConfigFile()
        toml.path = ".codex/config.toml"
        toml.text = "model = \"gpt-5.6-sol\"\n\n[mcp_servers.scorer]\ncommand = \"node\"\nargs = [\"tools/scorer-mcp.js\"]\n"
        toml.bytes = UInt64(toml.text.utf8.count)
        var hooks = BNProjectConfigFile()
        hooks.path = ".codex/hooks.json"
        hooks.text = "{\n  \"PostToolUse\": [{\"command\": \"./tools/lint.sh\"}]\n}\n"
        hooks.bytes = UInt64(hooks.text.utf8.count)
        config.files = [toml, hooks]
        config.digest = "9f2c4e1a7b3d5f60812a4c6e8b0d2f4a6c8e0b2d4f6a8c0e2b4d6f8a0c2e4b6d"
        return config
    }()

    /// The answer of `list_models` for the Codex chat: the four models of
    /// the recording `limits` that are not hidden, `gpt-6-astra` the
    /// default, and the efforts of the model of the chat.
    public static let models: BNModelList = {
        var list = BNModelList()
        list.models = [
            model("gpt-6-astra", "GPT-6-Astra", isDefault: true),
            model("gpt-5.6-sol", "GPT-5.6-Sol"),
            model("gpt-5.6-terra", "GPT-5.6-Terra"),
            model("gpt-5.6-luna", "GPT-5.6-Luna"),
        ]
        list.efforts = ["low", "medium", "high", "xhigh", "max", "ultra"]
        return list
    }()

    /// The answer of `list_models` for a Claude Code chat or entry: the
    /// list of the engine (CONTRACTS-5.md section 11, 25 Nov 2026), its own
    /// setting first, and the efforts of `claude --effort`.
    public static let claudeModels: BNModelList = {
        var list = BNModelList()
        list.models = [
            model("", "Default", note: "The model of your Claude settings", isDefault: true),
            model("fable", "Fable 5.2", note: "For the hardest work"),
            model("opus", "Opus 5.5", note: "Deep work"),
            model("sonnet", "Sonnet 5.5", note: "Everyday work"),
            model("haiku", "Haiku 5.5", note: "Fast and light"),
        ]
        list.efforts = ["low", "medium", "high", "xhigh", "max"]
        return list
    }()

    /// The answer of `list_models` for a chat or an entry of `agent` in the
    /// registry `agents`: `claudeModels` for Claude Code, `models` for any
    /// other kind.
    public static func models(ofAgent agent: String, in agents: [BNAgent] = AgentSamples.agents) -> BNModelList {
        let id = AgentKinds.orClaude(agent)
        let kind = agents.first { $0.agentID == id }?.kind
        return kind == .claude || (kind == nil && id == AgentKinds.claude.builtInID) ? claudeModels : models
    }

    // MARK: - Private

    /// 12 Nov 2026, 2:30 PM in UTC.
    private static let start: UInt64 = 1_794_493_800_000

    private static let commit: BNItem = tool(
        "exec-2", "shell", .execute, title: "git commit -m \"Fix the tie-break rank\"", input: denyAndStopApproval.inputJson, status: .awaitingApproval)

    private struct Log {
        var seq: UInt64 = 0
        var tsMs = AgentSamples.start
        var turn: String
        var events: [BNAgentEvent] = []

        init(turn: String) { self.turn = turn }

        mutating func stored(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
            seq += 1
            tsMs += 1_000
            var event = BNAgentEvent()
            event.seq = seq
            event.tsMs = tsMs
            event.turnID = turn
            event.itemID = item
            event.body = body
            events.append(event)
        }
    }

    private static func agent(
        _ id: String, _ kind: BNAgentKind, _ name: String, _ command: [String], flavor: String = "", builtIn: Bool = false,
        env: [(String, String)] = [], provider: (String, [String])? = nil
    ) -> BNAgent {
        var agent = BNAgent()
        agent.agentID = id
        agent.kind = kind
        agent.name = name
        agent.command = command
        agent.flavor = flavor
        agent.builtIn = builtIn
        agent.env = env.map { pair in
            var variable = BNAgentEnv()
            variable.name = pair.0
            variable.value = pair.1
            return variable
        }
        if let provider {
            agent.modelProvider.provider = provider.0
            agent.modelProvider.models = provider.1
        }
        return agent
    }

    private static func status(_ id: String, found: Bool, version: String, tested: Bool, login: BNAgentLogin, hint: String = "") -> BNAgentStatus {
        var status = BNAgentStatus()
        status.agentID = id
        status.account = "a"
        status.found = found
        status.version = version
        status.tested = tested
        status.login = login
        status.loginHint = hint
        return status
    }

    private static func choice(_ id: String, _ label: String, _ kind: BNApprovalOption) -> BNApprovalChoice {
        var choice = BNApprovalChoice()
        choice.id = id
        choice.label = label
        choice.kind = kind
        return choice
    }

    private static func notice(_ level: BNNoticeLevel, _ text: String, action: String, subject: String = "") -> BNNotice {
        var notice = BNNotice()
        notice.level = level
        notice.text = text
        notice.action = action
        notice.subject = subject
        return notice
    }

    private static func model(_ id: String, _ name: String, note: String = "", isDefault: Bool = false) -> BNModelChoice {
        var model = BNModelChoice()
        model.id = id
        model.name = name
        model.note = note
        model.isDefault = isDefault
        return model
    }

    private static func user(_ promptID: String, _ text: String) -> BNItem {
        var block = BNPromptBlock()
        block.text = text
        var item = BNItem()
        item.itemID = "prompt-\(promptID)"
        item.kind = .userMessage
        item.blocks = [block]
        return item
    }

    private static func tool(_ id: String, _ name: String, _ kind: BNToolKind, title: String, input: String, status: BNToolStatus) -> BNItem {
        var item = BNItem()
        item.itemID = id
        item.kind = .toolCall
        item.name = name
        item.toolKind = kind
        item.title = title
        item.inputJson = input
        item.status = status
        return item
    }

    private static func completed(_ item: BNItem) -> BNItemCompleted {
        var body = BNItemCompleted()
        body.item = item
        return body
    }

    private static func updated(_ item: BNItem) -> BNItemUpdated {
        var body = BNItemUpdated()
        body.item = item
        return body
    }

    private static func sessionState(_ state: BNSessionState) -> BNSessionStateChanged {
        var body = BNSessionStateChanged()
        body.state = state
        return body
    }
}
