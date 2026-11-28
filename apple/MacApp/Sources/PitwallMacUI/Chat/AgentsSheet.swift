import PitwallKit

// Card A40. The models and actions of the agents of a host: the registry
// with the status of each entry, and the form that adds or edits one. Card
// A948: both are the Settings window's Agents page
// (`Settings/Pages/Agents*.swift`). The rows and the checks are
// `AgentRegistry` and `AgentDraft` (PitwallKit). CONTRACTS-5.md 18.4.

// MARK: - The rows (card A948: the Settings window's Agents page)

/// What "Installed" of the Agents page shows for a host. Its owner (card A42,
/// then A948) makes it from the registry, the answers of `check_agent` and
/// the chats of the host. The sheet that showed it is gone (card A948).
public struct AgentsSheetModel: Equatable, Sendable {
    public var hostName = ""
    /// `AgentRegistry.rows`.
    public var rows: [AgentRow] = []
    /// The version that `check_agent` found, by `agent_id`; none for an agent
    /// that was not checked or not found.
    public var versions: [String: String] = [:]
    /// Why the host refused the last command of a row, by `agent_id`.
    public var rowErrors: [String: String] = [:]
    /// The form of an entry, open on the page. `nil`: none.
    public var form: AgentEditModel?

    public init() {}
}

/// What the owner did on the rows of "Installed".
public enum AgentsSheetAction: Equatable, Sendable {
    /// "Add an agent": the form of a new entry, an empty `AgentDraft`.
    case add
    /// "Edit" of a row: its form, `AgentDraft(agent:)`.
    case edit(agentID: String)
    /// "Remove" of a row: `remove_agent`.
    case remove(agentID: String)
    /// The command of a row that is not built in, typed in its field: the
    /// same `upsert_agent` as "Save" of its form, with only the command
    /// changed, when the draft has no problem. `hostID` is the host of the
    /// row: when the page shows another host now, nothing is sent (card A948b).
    case setCommand(hostID: String, agentID: String, command: String)
    /// A button of 18.1 under a blocked status.
    case line(agentID: String, AgentLineAction)
}

// MARK: - The form

/// What the form of an entry shows. Its owner (card A42) keeps the draft.
public struct AgentEditModel: Equatable, Sendable {
    public var draft = AgentDraft()
    /// `upsert_agent` is on its way.
    public var isSaving = false
    /// Why the host refused. Empty: it did not.
    public var error = ""

    public init() {}

    /// A new entry: `draft.agentID` is empty.
    public var isNew: Bool { draft.agentID.isEmpty }
}

public enum AgentEditAction: Equatable, Sendable {
    /// A field changed by the hand of the owner: the whole new draft. The
    /// owner of the view sets a new model with it.
    case changed(AgentDraft)
    /// "Save": `upsert_agent` with `draft.agent(existing:)`.
    case save(AgentDraft)
    /// "Log in…" under the provider: `open_agent_login` of the entry
    /// (18.5). Only for an entry that exists.
    case logIn
    case cancel
}
