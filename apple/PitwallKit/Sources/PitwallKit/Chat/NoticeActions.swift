import Foundation

// Card A41. Nothing is a dead end: the buttons under a notice of a chat
// that cannot go on, the texts of a checkpoint that cannot be restored as
// it is, and the line above the login terminal. Pure. CONTRACTS-5.md 18.5,
// 18.6, 5.10 and section 16 rule 5. The views are in
// `Chat/BlockedViews.swift` of the Mac app and in `ChatListView`.

/// What a button under a notice does. The owner of the list (card A42)
/// runs it.
public enum NoticeButtonAction: Equatable, Sendable {
    /// "Copy the install command": put this text on the pasteboard. The app
    /// never runs it.
    case copyInstall(String)
    /// "Open a terminal on <host>": `open_agent_login` (nothing is typed
    /// when the program is not found).
    case openAgentTerminal
    /// "Check again": `check_agent`, then `retry_chat` when it is found.
    case checkAgain
    /// "Log in…": `open_agent_login`, the line of 18.5 above the terminal,
    /// then `retry_chat` when the tab closes.
    case logIn
    /// "Start a new session": the confirmation `NoticeActions.newSession…`,
    /// then `update_chat` with `new_session`, then `retry_chat`.
    case startNewSession
    /// "Choose a model": opens the model picker; a choice sends
    /// `update_chat`, then `retry_chat`.
    case chooseModel
    /// "Manage agents…": the agents sheet (card A40).
    case manageAgents
    /// "Open the file": the editor of part 6 at this path.
    case openFile(String)
    /// "Show the folder": the Files drawer at this path (it ends with "/").
    case showFolder(String)
    /// "Open a terminal there": `open_terminal` in the folder of the workspace.
    case openTerminalThere
    /// "Start anyway": `read_project_config`, the confirmation
    /// (`ProjectConfigSheet`), `allow_project_config`, then `retry_chat`.
    case startAnyway
    /// "Remove it": `remove_nested_repo` with this path.
    case removeNestedRepo(String)
    /// "Keep it": the app hides the buttons of the notice. Nothing goes to
    /// the host.
    case keepNestedRepo
    /// "Retry": `retry_chat`.
    case retry
    /// "Retry" of a chat whose process lives while its hub did not start:
    /// `stop_chat`, then `retry_chat`.
    case stopThenRetry
}

/// One button under a notice.
public struct NoticeButton: Equatable, Sendable {
    public var title: String
    public var action: NoticeButtonAction

    public init(title: String, action: NoticeButtonAction) {
        self.title = title
        self.action = action
    }
}

/// What the buttons need to know of the chat.
public struct NoticeContext: Equatable, Sendable {
    /// `Chat.agent`.
    public var agentID = ""
    /// The name of that agent (`AgentChoices.name(of:in:)`).
    public var agentName = ""
    /// The name of the host of the chat.
    public var hostName = ""
    /// The agent process of the chat lives (its session state is not
    /// `EXITED` and not unknown).
    public var processLives = false

    public init(agentID: String = "", agentName: String = "", hostName: String = "", processLives: Bool = false) {
        self.agentID = agentID
        self.agentName = agentName
        self.hostName = hostName
        self.processLives = processLives
    }
}

/// A restore that needs the owner (CONTRACTS-5.md section 16 rule 5, 18.6).
public enum CheckpointProblem: Equatable, Sendable {
    /// The result `check_needed`.
    case checkNeeded(n: UInt32, estimatedMs: UInt64)
    /// "Checkpoint <n> is gone from the repository."
    case gone(n: UInt32)
    /// "Checkpoint <n> is damaged in the repository."
    case damaged(n: UInt32)
}

public enum NoticeActions {
    /// The text of the confirmation of "Start a new session" (18.6).
    public static let newSessionConfirmation = "The agent will not remember this chat."

    /// The text of the confirmation of "Restore without the check"
    /// (section 16 rule 5).
    public static let noCheckConfirmation = "The files can then differ from the checkpoint, if an agent changed it in the repository."

    /// The buttons under a notice, in order, by its `action` (the table of
    /// CONTRACTS-5.md 18.6). `name` is `context.agentName`, `host`
    /// `context.hostName`.
    ///
    /// - "install": "Copy the install command" (`.copyInstall` with
    ///   `AgentInstall.commands[context.agentID]`; only when there is one),
    ///   "Open a terminal on <host>" (`.openAgentTerminal`), "Check again"
    ///   (`.checkAgain`).
    /// - "login": "Log in…" (with U+2026, `.logIn`).
    /// - "new_session": "Start a new session" (`.startNewSession`).
    /// - "choose_model": "Choose a model" (`.chooseModel`).
    /// - "manage_agents": "Manage agents…" (`.manageAgents`); and, when the
    ///   text starts with "This agent speaks version", also "Check again"
    ///   (`.checkAgain`).
    /// - "project_config": first, by `subject` (CONTRACTS-5.md 5.10 rule 4
    ///   and 18.6): a `subject` that ends with "/" is a folder and gives
    ///   "Show the folder" (`.showFolder(subject)`); another `subject` that
    ///   is not empty is a regular file and gives "Open the file"
    ///   (`.openFile(subject)`); an empty `subject` gives "Open a terminal
    ///   there" (`.openTerminalThere`): for a link, a FIFO or another kind
    ///   of entry the engine leaves `subject` empty and writes the path in
    ///   the text of the notice. Then "Start anyway" (`.startAnyway`).
    /// - "fix_on_host": "Open a terminal there" (`.openTerminalThere`),
    ///   "Retry" (`.retry`).
    /// - "nested_repo": "Remove it" (`.removeNestedRepo(subject)`), "Keep
    ///   it" (`.keepNestedRepo`).
    /// - "retry": "Retry": `.stopThenRetry` when the text is "The tools of
    ///   Bastion did not start in this chat." and `context.processLives`,
    ///   else `.retry`.
    /// - "agent_changed" (part 14, CONTRACTS-14.md 8.1 point 3): the line
    ///   of a change of agent. With a `subject` (the handoff file): "Show
    ///   what it got" (`.openFile(subject)`). Without one: no button.
    /// - Any other action that is not empty (of a newer engine): "Retry"
    ///   (`.retry`), so no notice is a dead end.
    /// - An empty action: no button.
    public static func buttons(action: String, subject: String, text: String, context: NoticeContext) -> [NoticeButton] {
        let host = context.hostName
        switch action {
        case "":
            return []
        case "install":
            var list: [NoticeButton] = []
            if let command = AgentInstall.commands[context.agentID] {
                list.append(NoticeButton(title: "Copy the install command", action: .copyInstall(command)))
            }
            list.append(NoticeButton(title: "Open a terminal on \(host)", action: .openAgentTerminal))
            list.append(NoticeButton(title: "Check again", action: .checkAgain))
            return list
        case "login":
            return [NoticeButton(title: "Log in…", action: .logIn)]
        case "new_session":
            return [NoticeButton(title: "Start a new session", action: .startNewSession)]
        case "choose_model":
            return [NoticeButton(title: "Choose a model", action: .chooseModel)]
        case "manage_agents":
            var list = [NoticeButton(title: "Manage agents…", action: .manageAgents)]
            if text.hasPrefix("This agent speaks version") {
                list.append(NoticeButton(title: "Check again", action: .checkAgain))
            }
            return list
        case "project_config":
            // The kind of the entry comes from `subject` alone: the engine
            // leaves it empty for a link or a FIFO, and the text is only a text.
            var list: [NoticeButton]
            if subject.hasSuffix("/") {
                list = [NoticeButton(title: "Show the folder", action: .showFolder(subject))]
            } else if !subject.isEmpty {
                list = [NoticeButton(title: "Open the file", action: .openFile(subject))]
            } else {
                list = [NoticeButton(title: "Open a terminal there", action: .openTerminalThere)]
            }
            list.append(NoticeButton(title: "Start anyway", action: .startAnyway))
            return list
        case "fix_on_host":
            return [
                NoticeButton(title: "Open a terminal there", action: .openTerminalThere),
                NoticeButton(title: "Retry", action: .retry),
            ]
        case "nested_repo":
            return [
                NoticeButton(title: "Remove it", action: .removeNestedRepo(subject)),
                NoticeButton(title: "Keep it", action: .keepNestedRepo),
            ]
        case "agent_changed":
            // The change is done: the only thing to do is to read what the
            // new agent got.
            return subject.isEmpty ? [] : [NoticeButton(title: "Show what it got", action: .openFile(subject))]
        case "retry":
            let stops = text == "The tools of Bastion did not start in this chat." && context.processLives
            return [NoticeButton(title: "Retry", action: stops ? .stopThenRetry : .retry)]
        default:
            // An action of a newer engine: no notice is a dead end.
            return [NoticeButton(title: "Retry", action: .retry)]
        }
    }

    /// The line above the login terminal (18.5, 17.3), for the agent of
    /// `open_agent_login`, its `status` from `check_agent` (`nil`: none):
    /// - kind `CODEX` with a model provider: "Set up the provider
    ///   <provider> in the config of Codex, and its key as Codex asks for
    ///   it. Then press Retry."
    /// - kind `CODEX`, and kind `ACP` with the flavor "opencode": "Follow
    ///   the login of <name> below, then close this tab." (the host typed
    ///   the command);
    /// - kind `CLAUDE`: "Run `claude` here and log in, then close this tab."
    ///   (with the backquotes);
    /// - another `ACP` agent: `status.loginHint` when it is not empty, else
    ///   "Log in with the agent's own command, then close this tab."
    /// - any other kind: the line of a plain `ACP` agent.
    ///
    /// `<name>` is `agent.name` (the `agent_id` when it is empty).
    public static func loginLine(agent: PWAgent, status: PWAgentStatus?) -> String {
        let name = agent.name.isEmpty ? agent.agentID : agent.name
        let follow = "Follow the login of \(name) below, then close this tab."
        switch agent.kind {
        case .codex:
            if agent.hasModelProvider, !agent.modelProvider.provider.isEmpty {
                return "Set up the provider \(agent.modelProvider.provider) in the config of Codex, and its key as Codex asks for it. Then press Retry."
            }
            return follow
        case .claude:
            return "Run `claude` here and log in, then close this tab."
        case .acp where agent.flavor == "opencode":
            return follow
        default:
            if let hint = status?.loginHint, !hint.isEmpty { return hint }
            return "Log in with the agent's own command, then close this tab."
        }
    }

    /// The problem of a restore from the message of a `FAILED_PRECONDITION`
    /// of `restore_checkpoint`: a message that starts with "Checkpoint
    /// <n> is gone from the repository." is `.gone(n)`, one that starts
    /// with "Checkpoint <n> is damaged in the repository." is
    /// `.damaged(n)` (`n` is one or more digits that fit a `UInt32`).
    /// Any other message: `nil` (the app shows it as any error).
    public static func checkpointProblem(fromMessage message: String) -> CheckpointProblem? {
        guard let (n, rest) = leadingNumber(of: message, after: "Checkpoint ") else { return nil }
        if rest.hasPrefix(" is gone from the repository.") { return .gone(n: n) }
        if rest.hasPrefix(" is damaged in the repository.") { return .damaged(n: n) }
        return nil
    }

    /// The text of the question of `check_needed`: "Checking checkpoint <n>
    /// takes about <time>." with `<time>` from `estimatedMs`: the seconds,
    /// rounded up, when under 60 ("1 second", "<s> seconds"); else the
    /// minutes, rounded up from those seconds, when under 60 ("1 minute",
    /// "<m> minutes"); else the hours, rounded up from those minutes ("1
    /// hour", "<h> hours"). With `estimatedMs` 0 (not known): "Checking
    /// checkpoint <n> takes a long time."
    public static func checkNeededText(n: UInt32, estimatedMs: UInt64) -> String {
        let milliseconds = estimatedMs
        guard milliseconds > 0 else { return "Checking checkpoint \(n) takes a long time." }
        let seconds = milliseconds / 1000 + (milliseconds % 1000 > 0 ? 1 : 0)
        let time: String
        if seconds < 60 {
            time = seconds == 1 ? "1 second" : "\(seconds) seconds"
        } else {
            let minutes = seconds / 60 + (seconds % 60 > 0 ? 1 : 0)
            if minutes < 60 {
                time = minutes == 1 ? "1 minute" : "\(minutes) minutes"
            } else {
                let hours = minutes / 60 + (minutes % 60 > 0 ? 1 : 0)
                time = hours == 1 ? "1 hour" : "\(hours) hours"
            }
        }
        return "Checking checkpoint \(n) takes about \(time)."
    }

    /// The sentence of the confirmation of "Start anyway" (5.10 rule 5),
    /// with `<name>` the name of the agent: "<name> will run the commands
    /// of these files outside the sandbox, with no question. The files can
    /// name programs of this workspace, and the agent can change those
    /// programs. So Start anyway trusts the code of this workspace from now
    /// on, until one of these files changes."
    public static func projectConfigSentence(agentName: String) -> String {
        "\(agentName) will run the commands of these files outside the sandbox, with no question. The files can name programs of this workspace, and the agent can change those programs. So Start anyway trusts the code of this workspace from now on, until one of these files changes."
    }

    /// The text that stands in the place of "Start anyway" when
    /// `read_project_config` gave no digest (5.10 rule 6): "The config of
    /// <name> in this workspace is too large to show. Make it smaller on
    /// the host, then press Retry."
    public static func tooLargeText(agentName: String) -> String {
        "The config of \(agentName) in this workspace is too large to show. Make it smaller on the host, then press Retry."
    }

    /// `prefix`, then one or more ASCII digits that fit a `UInt32`: the
    /// number and what follows it.
    private static func leadingNumber(of message: String, after prefix: String) -> (UInt32, Substring)? {
        guard message.hasPrefix(prefix) else { return nil }
        let tail = message.dropFirst(prefix.count)
        let digits = tail.prefix { $0.isASCII && $0.isNumber }
        guard let n = UInt32(digits) else { return nil }
        return (n, tail.dropFirst(digits.count))
    }
}
