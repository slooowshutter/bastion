import AppKit
import PitwallKit

// Card A405. The sub-agents tab of the organization settings
// (CONTRACTS-4.md 11.7, 12.1, 12.2, 12.5): the list of the sub-agents of one
// organization by family, and the edit form. The view gives actions; the
// wiring (card A408) sends the commands and puts the tab into
// `OrganizationSettingsSheet`. Every color, size and font comes from
// `Theme`.
//
// The prompt of the `host` stream is empty (12.2): the form of a sub-agent
// that exists waits for `read_subagent` before it shows a prompt, and never
// saves an empty prompt over a real one.

/// One row of the list.
public enum SubAgentsRow: Equatable, Sendable {
    /// The head of a family: "Claude", "OpenCode", and "Codex: not
    /// supported yet" (shown off: `enabled` false, and never a sub-agent
    /// under it, 12.5).
    case family(title: String, enabled: Bool)
    /// A sub-agent: its name, and "<model> · <tools>", where the model is
    /// "the model of the chat" when empty and the tools are "all tools"
    /// when empty, else "1 tool" or "<n> tools".
    case subagent(id: String, name: String, detail: String)
}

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

    /// A new sub-agent with a new ID (`PitwallID.make()`).
    public init(organizationID: String) {
        self.isNew = true
        self.subagentID = PitwallID.make()
        self.organizationID = organizationID
        self.promptLoaded = true
    }

    /// The form of a sub-agent of the stream (or of `read_subagent`).
    /// `promptLoaded` is true only when `subagent.prompt` is not empty.
    public init(subagent: PWSubAgent) {
        notBuilt("A405")
    }

    /// The names of `toolsText`: each line with its spaces at both ends
    /// cut, the empty lines left out.
    public var tools: [String] {
        notBuilt("A405")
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
        notBuilt("A405")
    }

    /// The sub-agent to send in `upsert_subagent`, with `tools` as above.
    /// Call it only when `validate()` is empty.
    public func subagent() -> PWSubAgent {
        notBuilt("A405")
    }
}

/// What the sub-agents tab shows for one organization.
public struct SubAgentsModel: Equatable, Sendable {
    public var organizationID: String
    /// The sub-agents of the host (`ToolsStore.subagents`); only those of
    /// `organizationID` show.
    public var subagents: [PWSubAgent] = []
    /// The form over the list. `nil`: the list shows.
    public var form: SubAgentForm?
    /// The error of the last command. Empty: none.
    public var error = ""

    public init(organizationID: String) {
        self.organizationID = organizationID
    }

    /// `.family("Claude")` and its sub-agents by name, `.family("OpenCode")`
    /// and its sub-agents by name, then `.family("Codex: not supported
    /// yet", enabled: false)`. A family head shows also with no sub-agent.
    public var rows: [SubAgentsRow] {
        notBuilt("A405")
    }
}

/// What the owner did in the sub-agents tab.
public enum SubAgentsAction: Equatable, Sendable {
    /// "Add": the owner of the view opens a new form.
    case add
    /// A click on a sub-agent: the owner sends `read_subagent` and opens
    /// its form with the prompt.
    case read(subagentID: String)
    case upsert(PWSubAgent)
    /// "Remove" of the form of a sub-agent that exists.
    case remove(subagentID: String)
    case cancel
}

public enum SubAgentsID {
    public static let add = "subagents.add"
    public static let error = "subagents.error"
    public static func family(_ title: String) -> String { "subagents.family.\(title)" }
    public static func row(_ subagentID: String) -> String { "subagents.row.\(subagentID)" }
    public static let formName = "subagents.form.name"
    /// A pop-up with "Claude", "OpenCode", and "Codex: not supported yet"
    /// (not enabled). The `representedObject` of each item is the family.
    public static let formFamily = "subagents.form.family"
    public static let formDescription = "subagents.form.description"
    /// An `NSTextView`.
    public static let formPrompt = "subagents.form.prompt"
    /// A combo box: free text, with the hints `haiku`, `sonnet`, `opus`
    /// for Claude.
    public static let formModel = "subagents.form.model"
    /// An `NSTextView`: one name per line.
    public static let formTools = "subagents.form.tools"
    /// "Empty: all tools." under the tools.
    public static let formToolsHint = "subagents.form.toolsHint"
    public static let formProblems = "subagents.form.problems"
    public static let save = "subagents.form.save"
    public static let remove = "subagents.form.remove"
    public static let cancel = "subagents.form.cancel"
}

/// The sub-agents tab: the list, or the form of `model.form` over it.
///
/// The list is "dumb": "Add" sends `.add`, a click on a row sends `.read`.
/// The form keeps its own copy of `model.form` while it is open, as the
/// servers sheet does (a new model with a form of another `subagentID`
/// replaces it; with the same ID, a prompt that arrived is taken and the
/// rest that was typed stays). "Save" is enabled when `validate()` is empty
/// and sends `.upsert(form.subagent())`; "Remove" (only for one that
/// exists) sends `.remove`; "Cancel" sends `.cancel`.
public final class SubAgentsEditor: NSView {
    public var model: SubAgentsModel {
        get { notBuilt("A405") }
        set { notBuilt("A405") }
    }

    public var onAction: (@MainActor (SubAgentsAction) -> Void)?

    public init(model: SubAgentsModel) {
        notBuilt("A405")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("SubAgentsEditor is made in code")
    }
}
