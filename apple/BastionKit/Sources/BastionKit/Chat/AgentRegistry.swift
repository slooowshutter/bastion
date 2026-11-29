import Foundation

// Card A40. The agents of a host: the rows of the registry with their
// status, and the form that adds or edits an entry, with the checks of
// CONTRACTS-5.md 3.1 and 17.1 that the app can make before the host makes
// them again. Pure. Every limit comes from `Limits` (CONTRACTS-5.md section
// 20). The Mac app shows them in the Agents page of Settings
// (`AgentsPage`, its form in `AgentsForms`).

/// The form of an entry that the owner adds or edits. Every field is text,
/// as the owner types it. A built-in entry is never edited here
/// (CONTRACTS-5.md 18.4).
public struct AgentDraft: Equatable, Sendable {
    /// The `agent_id` of the entry that is edited. Empty: a new entry.
    public var agentID = ""
    public var name = ""
    /// `ACP` or `CODEX` (18.4). It never changes for an entry that exists.
    public var kind: BNAgentKind = .acp
    /// The program and its first arguments, split by white space.
    public var command = ""
    /// One variable for each line: `NAME=value`.
    public var variables = ""
    /// The ID of the model provider. Empty: none.
    public var provider = ""
    /// The models of the provider, split by "," and line ends.
    public var models = ""
    /// The `flavor` of the entry that is edited. For a new entry it comes
    /// from `kind` and `command` (see `flavor`).
    public var editedFlavor = ""

    /// An empty form for a new entry of the kind `ACP`.
    public init() {}

    /// The form of an entry that exists: `agentID`, `name`, `kind`,
    /// `editedFlavor` as they are; `command` its entries joined with one
    /// space; `variables` one line `NAME=value` for each, joined with "\n";
    /// `provider` and `models` (joined with ", ") of `modelProvider`.
    public init(agent: BNAgent) {
        agentID = agent.agentID
        name = agent.name
        kind = agent.kind
        editedFlavor = agent.flavor
        command = agent.command.joined(separator: " ")
        variables = agent.env.map { "\($0.name)=\($0.value)" }.joined(separator: "\n")
        provider = agent.modelProvider.provider
        models = agent.modelProvider.models.joined(separator: ", ")
    }

    /// The flavor of the entry: for an entry that is edited,
    /// `editedFlavor`; for a new one, "opencode" when `kind` is `ACP` and
    /// the first part of `command` is "opencode", else "".
    public var flavor: String {
        if !agentID.isEmpty { return editedFlavor }
        let program = commandParts.first ?? ""
        return AgentKinds.all.first { $0.kind == kind && !$0.flavor.isEmpty && $0.flavor == program }?.flavor ?? ""
    }

    /// The form shows the model provider (CONTRACTS-5.md 3.1): for the kind
    /// `CODEX`, and for the kind `ACP` with `flavor` "opencode".
    public var canHaveProvider: Bool {
        AgentKinds.of(kind, flavor: flavor)?.takesProvider ?? false
    }

    /// What stops a save, in this order, each text once; empty when the
    /// form can be saved. The parts of `command` are its words split by
    /// white space; a line of `variables` that is only white space is not
    /// a variable; a name and a value are the text before and after the
    /// first "=" of a line, the name without white space at its ends, the
    /// value as written. `n` counts the lines from 1.
    ///
    /// A size in a text is written here as `<Limits.x>`: the text holds the
    /// value of that constant in decimal, with no separator (for example
    /// "1024"), built from `Limits.x` in the code (`"\(Limits.x)"`), never
    /// with the number written a second time (AGENTS.md rule 8). A size
    /// at its limit is accepted; one past it gives the text.
    ///
    /// 1. The name is empty without the white space at its ends: "Give the
    ///    agent a name." More than `Limits.agentNameMax` characters: "The
    ///    name is longer than <Limits.agentNameMax> characters." A control
    ///    character: "The name has a control character."
    /// 2. No part in `command`: "Write the command of the agent." More
    ///    than `Limits.agentArgsMax` parts: "The command has more than
    ///    <Limits.agentArgsMax> parts." A part above
    ///    `Limits.agentArgMaxBytes` bytes (UTF-8): "A part of the command is
    ///    longer than <Limits.agentArgMaxBytes> bytes." The first part holds a
    ///    "/": "The command starts with the name of a program, not a path:
    ///    the host finds the program." Another part starts with "/" or "~"
    ///    (or the first one starts with "~"): "No part of the command may
    ///    be a path of the host."
    /// 3. For each variable, in order, at most one text from the first
    ///    check that fails, in this order: a line with no "=": "Line <n> of
    ///    the variables has no =." A name that does not match
    ///    `[A-Za-z_][A-Za-z0-9_]*` or is longer than
    ///    `Limits.agentEnvNameMax` characters: "<name> is not a name of a
    ///    variable." (an empty name reads "The name of line <n>"). A name
    ///    that ends with KEY, TOKEN, SECRET or PASSWORD, in any case:
    ///    "<name> looks like a key. Never put a key or a password here." A
    ///    name that Bastion sets itself or that moves an agent's config (it
    ///    starts with `CODEX_`, `CLAUDE_CONFIG`, `OPENCODE_CONFIG`,
    ///    `BASTION_` or `XDG_`, or it is `HOME`; these compare with their
    ///    case): "<name> is set by Bastion itself." A value above
    ///    `Limits.agentEnvValueMaxBytes` bytes (UTF-8): "The value of <name>
    ///    is longer than <Limits.agentEnvValueMaxBytes> bytes." A value that
    ///    starts with "/" or "~": "The value of <name> is a path of the
    ///    host. Bastion keeps no path in an agent." Then, more than
    ///    `Limits.agentEnvMax` variables: "There are more than
    ///    <Limits.agentEnvMax> variables."
    /// 4. With `canHaveProvider` (else the provider and the models are not
    ///    looked at), in this order: a provider (trimmed) with a character
    ///    that is not a letter, a digit, "_", "-" or ".": "The ID of the
    ///    provider has a character that is not a letter, a digit, _, - or
    ///    ."; a provider longer than `Limits.agentIdMax` characters: "The ID
    ///    of the provider is longer than <Limits.agentIdMax> characters."; a
    ///    provider with no model: "Name at least one model of the
    ///    provider."; models with no provider: "Name the provider of these
    ///    models."; more than `Limits.agentModelsMax` models (empty ones
    ///    left out): "There are more than <Limits.agentModelsMax> models."
    public var problems: [String] {
        var out: [String] = []
        func add(_ text: String) {
            if !out.contains(text) { out.append(text) }
        }

        // 1. The name.
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            add("Give the agent a name.")
        } else {
            if trimmedName.count > Limits.agentNameMax { add("The name is longer than \(Limits.agentNameMax) characters.") }
            if trimmedName.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                add("The name has a control character.")
            }
        }

        // 2. The command.
        let parts = commandParts
        if parts.isEmpty {
            add("Write the command of the agent.")
        } else {
            if parts.count > Limits.agentArgsMax { add("The command has more than \(Limits.agentArgsMax) parts.") }
            if parts.contains(where: { $0.utf8.count > Limits.agentArgMaxBytes }) {
                add("A part of the command is longer than \(Limits.agentArgMaxBytes) bytes.")
            }
            if parts[0].contains("/") {
                add("The command starts with the name of a program, not a path: the host finds the program.")
            } else if parts[0].hasPrefix("~") {
                add("No part of the command may be a path of the host.")
            }
            if parts.dropFirst().contains(where: { $0.hasPrefix("/") || $0.hasPrefix("~") }) {
                add("No part of the command may be a path of the host.")
            }
        }

        // 3. The variables. The checks are a guard against a mistake, not a
        // proof that no secret is stored.
        var names = Set<String>()
        for entry in variableLines {
            guard let variable = entry.variable else {
                add("Line \(entry.number) of the variables has no =.")
                continue
            }
            let shown = variable.name.isEmpty ? "The name of line \(entry.number)" : variable.name
            names.insert(variable.name)
            if !Self.isVariableName(variable.name) {
                add("\(shown) is not a name of a variable.")
            } else if Self.looksLikeKey(variable.name) {
                add("\(variable.name) looks like a key. Never put a key or a password here.")
            } else if Self.isSetByBastion(variable.name) {
                add("\(variable.name) is set by Bastion itself.")
            } else if variable.value.utf8.count > Limits.agentEnvValueMaxBytes {
                add("The value of \(variable.name) is longer than \(Limits.agentEnvValueMaxBytes) bytes.")
            } else if variable.value.hasPrefix("/") || variable.value.hasPrefix("~") {
                add("The value of \(variable.name) is a path of the host. Bastion keeps no path in an agent.")
            }
        }
        if names.count > Limits.agentEnvMax { add("There are more than \(Limits.agentEnvMax) variables.") }

        // 4. The model provider.
        if canHaveProvider {
            let id = provider.trimmingCharacters(in: .whitespacesAndNewlines)
            let modelNames = modelList
            if id.unicodeScalars.contains(where: { !Self.isProviderCharacter($0) }) {
                add("The ID of the provider has a character that is not a letter, a digit, _, - or .")
            }
            if id.count > Limits.agentIdMax { add("The ID of the provider is longer than \(Limits.agentIdMax) characters.") }
            if !id.isEmpty, modelNames.isEmpty { add("Name at least one model of the provider.") }
            if id.isEmpty, !modelNames.isEmpty { add("Name the provider of these models.") }
            if modelNames.count > Limits.agentModelsMax { add("There are more than \(Limits.agentModelsMax) models.") }
        }
        return out
    }

    /// The entry to send with `upsert_agent`. `agent_id`: `agentID`, or for
    /// a new entry `AgentRegistry.newID(for: name, taken:)` with the IDs of
    /// `existing`. `kind`, `flavor`; `name` without white space at its
    /// ends; `command` the parts; `env` the variables in order (each name
    /// once: a later line with the same name wins, at the place of the
    /// first); `model_provider` set only with `canHaveProvider` and a
    /// provider: the provider trimmed, and the models trimmed, empty ones
    /// left out, in order. `built_in` false (the host sets it).
    public func agent(existing: [BNAgent]) -> BNAgent {
        var entry = BNAgent()
        entry.agentID = agentID.isEmpty ? AgentRegistry.newID(for: name, taken: existing.map(\.agentID)) : agentID
        entry.kind = kind
        entry.flavor = flavor
        entry.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.command = commandParts
        var order: [String] = []
        var values: [String: String] = [:]
        for case let variable? in variableLines.map(\.variable) {
            if values[variable.name] == nil { order.append(variable.name) }
            values[variable.name] = variable.value
        }
        entry.env = order.map { name in
            var variable = BNAgentEnv()
            variable.name = name
            variable.value = values[name] ?? ""
            return variable
        }
        let id = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        if canHaveProvider, !id.isEmpty {
            entry.modelProvider.provider = id
            entry.modelProvider.models = modelList
        }
        return entry
    }

    // MARK: - Reading the fields

    private var commandParts: [String] {
        command.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The lines of `variables` that are not only white space, with their
    /// number (from 1, empty lines counted) and, when they have a "=", the
    /// name and the value.
    private var variableLines: [(number: Int, variable: (name: String, value: String)?)] {
        var out: [(number: Int, variable: (name: String, value: String)?)] = []
        let lines = variables.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, line) in lines.enumerated() {
            if line.allSatisfy(\.isWhitespace) { continue }
            guard let equals = line.firstIndex(of: "=") else {
                out.append((index + 1, nil))
                continue
            }
            let name = line[..<equals].trimmingCharacters(in: .whitespacesAndNewlines)
            out.append((index + 1, (name, String(line[line.index(after: equals)...]))))
        }
        return out
    }

    private var modelList: [String] {
        models.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func isVariableName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= Limits.agentEnvNameMax else { return false }
        let startsRight = first == "_" || isASCIILetter(first)
        return startsRight && name.unicodeScalars.allSatisfy { $0 == "_" || isASCIILetter($0) || isASCIIDigit($0) }
    }

    /// A name that ends with a word of a secret. "KEYBOARD_LAYOUT" is not one.
    private static func looksLikeKey(_ name: String) -> Bool {
        let upper = name.uppercased()
        return ["KEY", "TOKEN", "SECRET", "PASSWORD"].contains { upper.hasSuffix($0) }
    }

    private static func isSetByBastion(_ name: String) -> Bool {
        name == "HOME" || ["CODEX_", "CLAUDE_CONFIG", "OPENCODE_CONFIG", "BASTION_", "XDG_"].contains { name.hasPrefix($0) }
    }

    private static func isProviderCharacter(_ scalar: Unicode.Scalar) -> Bool {
        isASCIILetter(scalar) || isASCIIDigit(scalar) || scalar == "_" || scalar == "-" || scalar == "."
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }

    private static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar)
    }
}

/// One entry in the agents sheet.
public struct AgentRow: Equatable, Sendable, Identifiable {
    /// The `agent_id`.
    public var id: String
    /// `Agent.name`, or the ID when it is empty.
    public var name: String
    /// `AgentRegistry.kindText`.
    public var kindText: String
    /// The parts of `command`, joined with one space.
    public var commandText: String
    /// `AgentRegistry.statusText`.
    public var statusText: String
    /// The status blocks the agent, or its version is not the tested one.
    public var statusIsProblem: Bool
    /// The buttons of 18.1 for a blocked status (`AgentChoices.line(…)
    /// .buttons`). Empty: none.
    public var buttons: [AgentLineButton]
    public var isBuiltIn: Bool
    /// The count of chats of the host whose `agent` is this ID.
    public var chatCount: Int

    public init(
        id: String, name: String, kindText: String, commandText: String, statusText: String, statusIsProblem: Bool, buttons: [AgentLineButton], isBuiltIn: Bool,
        chatCount: Int
    ) {
        self.id = id
        self.name = name
        self.kindText = kindText
        self.commandText = commandText
        self.statusText = statusText
        self.statusIsProblem = statusIsProblem
        self.buttons = buttons
        self.isBuiltIn = isBuiltIn
        self.chatCount = chatCount
    }

    /// "Edit" and "Remove" are shown: the entry is not built in.
    public var canEdit: Bool { !isBuiltIn }
    /// "Remove" is enabled: not built in, and no chat names it.
    public var canRemove: Bool { !isBuiltIn && chatCount == 0 }
    /// The title of "Remove": "Remove", or "Used by 1 chat" / "Used by <n>
    /// chats" when a chat names the entry (the button is then off).
    public var removeTitle: String {
        switch chatCount {
        case 0: "Remove"
        case 1: "Used by 1 chat"
        default: "Used by \(chatCount) chats"
        }
    }
}

public enum AgentRegistry {
    /// One row for each entry of `agents`, in that order (the order of the
    /// host, which puts the built-in entries first). `statuses` by
    /// `agent_id`; `chats` are every chat of the host.
    public static func rows(agents: [BNAgent], statuses: [String: BNAgentStatus], chats: [BNChat], hostName: String) -> [AgentRow] {
        agents.map { agent in
            let status = statuses[agent.agentID]
            let text = statusText(status, of: agent)
            let line = AgentChoices.line(agent: agent, status: status, hostName: hostName)
            return AgentRow(
                id: agent.agentID,
                name: agent.name.isEmpty ? agent.agentID : agent.name,
                kindText: kindText(agent),
                commandText: agent.command.joined(separator: " "),
                statusText: text.text,
                statusIsProblem: text.isProblem,
                buttons: line.isBlocked ? line.buttons : [],
                isBuiltIn: agent.builtIn,
                chatCount: chats.filter { $0.agent == agent.agentID }.count)
        }
    }

    /// "Claude Code" for `CLAUDE`, "Codex" for `CODEX`, "ACP (OpenCode)"
    /// for `ACP` with the flavor "opencode", "ACP" for another `ACP`
    /// entry, and "Unknown kind" for any other value.
    public static func kindText(_ agent: BNAgent) -> String {
        guard let row = AgentKinds.of(agent) else { return "Unknown kind" }
        guard row.kind == .acp else { return row.name }
        return row.flavor.isEmpty ? "ACP" : "ACP (\(row.name))"
    }

    /// The status of an entry, from `check_agent`:
    /// - `nil`: "Not checked yet" (not a problem).
    /// - `found` false: "Not installed" (a problem).
    /// - Else the parts, joined with " · ": "Version <version>" ("No
    ///   version" when it is empty); for the kind `CODEX` and the flavor
    ///   "opencode", "tested" or "not tested with Bastion" (a problem); for
    ///   the kind `CODEX` with no model provider, "logged in" for
    ///   `LOGGED_IN` and "not logged in" for `LOGGED_OUT` (a problem), and
    ///   nothing for another value.
    ///
    /// The answer is the text and whether it is a problem.
    public static func statusText(_ status: BNAgentStatus?, of agent: BNAgent) -> (text: String, isProblem: Bool) {
        guard let status else { return ("Not checked yet", false) }
        guard status.found else { return ("Not installed", true) }
        var parts = [status.version.isEmpty ? "No version" : "Version \(status.version)"]
        var isProblem = false
        if AgentKinds.of(agent)?.showsTested == true {
            parts.append(status.tested ? "tested" : "not tested with Bastion")
            if !status.tested { isProblem = true }
        }
        if agent.kind == .codex, !agent.hasModelProvider || agent.modelProvider.provider.isEmpty {
            switch status.login {
            case .loggedIn: parts.append("logged in")
            case .loggedOut:
                parts.append("not logged in")
                isProblem = true
            default: break
            }
        }
        return (parts.joined(separator: " · "), isProblem)
    }

    /// The ID of a new entry, from its name (CONTRACTS-5.md 3.1: 1 to
    /// `Limits.agentIdMax` characters of "a" to "z", "0" to "9" and "-",
    /// the first a letter). The name in lower case; each run of characters
    /// that are not "a" to "z" or "0" to "9" becomes one "-"; no "-" at
    /// either end; "agent-" before it when it does not start with a
    /// letter (and "agent" alone when nothing is left); cut at
    /// `Limits.agentIdMax` with no "-" at the end. When `taken` holds it:
    /// "-2", "-3" and so on at its end (the base cut so the whole fits),
    /// the first that is free.
    public static func newID(for name: String, taken: [String]) -> String {
        var base = ""
        var pendingDash = false
        for scalar in name.lowercased().unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if pendingDash, !base.isEmpty { base.append("-") }
                pendingDash = false
                base.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        if base.isEmpty {
            base = "agent"
        } else if let first = base.unicodeScalars.first, !("a"..."z").contains(first) {
            base = "agent-" + base
        }
        func cut(_ text: String, to length: Int) -> String {
            var out = String(text.prefix(length))
            while out.hasSuffix("-") { out.removeLast() }
            return out
        }
        let head = cut(base, to: Limits.agentIdMax)
        if !taken.contains(head) { return head }
        var number = 2
        while true {
            let suffix = "-\(number)"
            let candidate = cut(base, to: Limits.agentIdMax - suffix.count) + suffix
            if !taken.contains(candidate) { return candidate }
            number += 1
        }
    }
}
