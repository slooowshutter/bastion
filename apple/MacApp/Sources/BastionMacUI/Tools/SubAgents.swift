import BastionKit

// Card A405. The sub-agents of one organization (CONTRACTS-4.md 11.7, 12.1,
// 12.2, 12.5): the model, the edit form and its checks, and the actions.
// Card A948: the Settings window's Agents page shows them; the wiring (card
// A408) sends the commands.
//
// The prompt of the `host` stream is empty (12.2): the form of a sub-agent
// that exists waits for `read_subagent` before it shows a prompt, and never
// saves an empty prompt over a real one.

/// The edit form of one sub-agent.
public struct SubAgentForm: Equatable, Sendable {
    public var isNew: Bool
    public var subagentID: String
    public var organizationID: String
    public var name = ""
    /// "claude" or "opencode".
    public var family = "claude"
    public var description = ""
    public var prompt = ""
    public var model = ""
    /// The tools, one name per line as typed. Empty: all.
    public var toolsText = ""
    /// The prompt is known: true for a new sub-agent, and after
    /// `read_subagent` gave it. While false, the prompt field is not
    /// enabled, shows "Reading the prompt…", and "Save" is not enabled.
    public var promptLoaded: Bool

    /// A new sub-agent with a new ID (`BastionID.make()`).
    public init(organizationID: String) {
        self.isNew = true
        self.subagentID = BastionID.make()
        self.organizationID = organizationID
        self.promptLoaded = true
    }

    /// The form of a sub-agent of the stream (or of `read_subagent`).
    /// `promptLoaded` is true only when `subagent.prompt` is not empty.
    public init(subagent: BNSubAgent) {
        self.isNew = false
        self.subagentID = subagent.subagentID
        self.organizationID = subagent.organizationID
        self.name = subagent.name
        self.family = subagent.family
        self.description = subagent.description_p
        self.prompt = subagent.prompt
        self.model = subagent.model
        self.toolsText = subagent.tools.joined(separator: "\n")
        self.promptLoaded = !subagent.prompt.isEmpty
    }

    /// The names of `toolsText`: each line with its spaces at both ends
    /// cut, the empty lines left out.
    public var tools: [String] {
        toolsText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The rules of 12.1 that the form breaks, one text each; empty when it
    /// may be saved. The texts:
    /// - "The name is 1 to <SUBAGENT_NAME_MAX> characters of a-z, 0-9 and
    ///   -, the first a letter." · "<name> is a built-in agent of Claude."
    ///   (`claude`, `explore`, `general-purpose`, `plan`,
    ///   `statusline-setup`, `web-fetch`)
    /// - "Codex is not supported yet." for the family `codex`, and "The
    ///   family is claude or opencode." for any other
    /// - "The description is 1 to <SUBAGENT_DESCRIPTION_MAX_BYTES> bytes,
    ///   with no control character but the line end."
    /// - "The prompt is 1 to <SUBAGENT_PROMPT_MAX_BYTES> bytes." (also
    ///   while `promptLoaded` is false)
    /// - "Not a model name: <model>." (13.2 rule 3: 1 to
    ///   <SUBAGENT_MODEL_MAX_BYTES> bytes, no space, no control character,
    ///   not starting with -) · for `opencode`: "An OpenCode model is
    ///   <provider>/<model>."
    /// - "More than <SUBAGENT_TOOLS_MAX> tools." · "<tool> is not a tool of
    ///   OpenCode." (the list of 10.3) · "<tool> is not a tool name." for
    ///   `claude` (A-Z, a-z, 0-9 and _)
    public func validate() -> [String] {
        var problems: [String] = []
        if !Self.isName(name) {
            problems.append("The name is 1 to \(Limits.subagentNameMax) characters of a-z, 0-9 and -, the first a letter.")
        } else if Self.builtInNames.contains(name) {
            problems.append("\(name) is a built-in agent of Claude.")
        }
        switch family {
        case "claude", "opencode": break
        case "codex": problems.append("Codex is not supported yet.")
        default: problems.append("The family is claude or opencode.")
        }
        if !Self.isDescription(description) {
            problems.append("The description is 1 to \(Limits.subagentDescriptionMaxBytes) bytes, with no control character but the line end.")
        }
        // An unread prompt counts as empty: the form must never save it.
        if !promptLoaded || prompt.isEmpty || prompt.utf8.count > Limits.subagentPromptMaxBytes {
            problems.append("The prompt is 1 to \(Limits.subagentPromptMaxBytes) bytes.")
        }
        if !model.isEmpty {
            if !Self.isModelName(model) {
                problems.append("Not a model name: \(model).")
            } else if family == "opencode", !model.contains("/") {
                problems.append("An OpenCode model is <provider>/<model>.")
            }
        }
        let names = tools
        if names.count > Limits.subagentToolsMax {
            problems.append("More than \(Limits.subagentToolsMax) tools.")
        }
        for tool in names {
            if family == "opencode" {
                if !Self.openCodeTools.contains(tool) { problems.append("\(tool) is not a tool of OpenCode.") }
            } else if !Self.isToolName(tool) {
                problems.append("\(tool) is not a tool name.")
            }
        }
        return problems
    }

    /// The sub-agent to send in `upsert_subagent`, with `tools` as above.
    /// Call it only when `validate()` is empty.
    public func subagent() -> BNSubAgent {
        var out = BNSubAgent()
        out.subagentID = subagentID
        out.organizationID = organizationID
        out.name = name
        out.family = family
        out.description_p = description
        out.prompt = prompt
        out.model = model
        out.tools = tools
        return out
    }

    private static let builtInNames: Set<String> = ["claude", "explore", "general-purpose", "plan", "statusline-setup", "web-fetch"]

    /// The built-in tools of OpenCode (10.3).
    private static let openCodeTools: Set<String> = ["bash", "read", "edit", "glob", "grep", "webfetch", "task", "todowrite", "websearch", "lsp", "skill"]

    private static func isName(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.first, scalars.count <= Limits.subagentNameMax else { return false }
        guard ("a"..."z").contains(first) else { return false }
        return scalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control
    }

    private static func isDescription(_ text: String) -> Bool {
        let bytes = text.utf8.count
        guard bytes >= 1, bytes <= Limits.subagentDescriptionMaxBytes else { return false }
        return !text.unicodeScalars.contains { isControl($0) && $0 != "\n" }
    }

    /// 13.2 rule 3.
    private static func isModelName(_ text: String) -> Bool {
        let bytes = text.utf8.count
        guard bytes >= 1, bytes <= Limits.subagentModelMaxBytes, !text.hasPrefix("-") else { return false }
        return !text.unicodeScalars.contains { isControl($0) || $0.properties.isWhitespace }
    }

    private static func isToolName(_ text: String) -> Bool {
        !text.isEmpty
            && text.unicodeScalars.allSatisfy {
                ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_"
            }
    }
}

/// What the sub-agents tab shows for one organization.
public struct SubAgentsModel: Equatable, Sendable {
    public var organizationID: String
    /// The sub-agents of the host (`ToolsStore.subagents`); only those of
    /// `organizationID` show.
    public var subagents: [BNSubAgent] = []
    /// The form over the list. `nil`: the list shows.
    public var form: SubAgentForm?
    /// The error of the last command. Empty: none.
    public var error = ""

    public init(organizationID: String) {
        self.organizationID = organizationID
    }
}

/// What the owner did in the sub-agents tab.
public enum SubAgentsAction: Equatable, Sendable {
    /// "Add": the owner of the view opens a new form.
    case add
    /// A click on a sub-agent: the owner sends `read_subagent` and opens
    /// its form with the prompt.
    case read(subagentID: String)
    case upsert(BNSubAgent)
    /// "Remove" of the form of a sub-agent that exists.
    case remove(subagentID: String)
    case cancel
}
