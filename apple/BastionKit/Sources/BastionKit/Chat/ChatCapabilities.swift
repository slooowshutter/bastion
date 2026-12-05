import Foundation

// Card A39. What the app may show for a chat, by its capabilities, and the
// choices of the model and effort pickers from `list_models`. Pure.
// CONTRACTS-5.md 3.6, section 11 and 18.2. The pickers are a part of
// `ComposerView` ("The pickers by capability").

/// The capabilities of a chat (`Chat.capabilities`, CONTRACTS-5.md 3.6). A
/// name that this build does not know is kept and changes nothing.
public struct ChatCapabilities: Equatable, Sendable {
    /// The names, as the host sent them.
    public var names: [String]

    public init(_ names: [String]) {
        self.names = names
    }

    /// `names` holds "model_list": the model picker asks `list_models`.
    public var hasModelList: Bool { names.contains("model_list") }
    /// `names` holds "effort": the effort picker is shown.
    public var hasEffort: Bool { names.contains("effort") }
    /// `names` holds "account": the account chip is a menu. Else a label.
    public var accountIsMenu: Bool { names.contains("account") }
    /// `names` holds "limits": the usage sheet shows the limit lines of
    /// the account (card A42 wires it).
    public var showsLimits: Bool { names.contains("limits") }
    /// `names` holds "deny_message": a deny can carry a text. No view reads
    /// it in part 5: the text field of a deny is not built in part 5
    /// (CONTRACTS-5.md 18.2).
    public var showsDenyMessage: Bool { names.contains("deny_message") }
    /// `names` holds "images": a picture goes to the agent as a picture.
    /// Else as its path, and its chip says so.
    public var sendsPictures: Bool { names.contains("images") }
    /// Card A318. `names` holds "steer": a message sent while a turn runs
    /// can go into that turn (CONTRACTS-3.md section 18).
    public var canSteer: Bool { names.contains("steer") }
}

/// What the model picker knows of the list of the engine.
public enum ModelPickerState: Equatable, Sendable {
    /// `list_models` is on its way.
    case loading
    /// The answer of `list_models`.
    case loaded(BNModelList)
    /// The command failed: the message of the host (`CommandError.message`).
    case failed(String)
}

public enum ModelChoices {
    /// The note of a choice that the agent does not list.
    public static let notListed = "Not in the list of the agent"

    /// The choices of the model picker, in order:
    ///
    /// 1. "Default": `id` "", `name` "Default". Its `note`: the `note` of
    ///    the model of `list` with the `id` "" (the agent's own setting, as
    ///    Claude Code's list has it) when there is one; else the name of the
    ///    first model with `is_default` (its `name`, or its `id` when the
    ///    name is empty); "" when none has it.
    /// 2. One for each other model of `list.models`, in order: `id` = its
    ///    `id`, `name` = its `name` (its `id` when the name is empty),
    ///    `note` = its `note`. A model whose `id` came before is left out.
    /// 3. When `current` is not empty and no model has that `id` (the owner
    ///    named it by hand): one more, `id` and `name` = `current`, `note`
    ///    `notListed`.
    public static func models(_ list: BNModelList, current: String) -> [AgentChoice] {
        let own = list.models.first { $0.id.isEmpty }
        let defaultModel = list.models.first(where: \.isDefault)
        let defaultName = own?.note ?? defaultModel.map { $0.name.isEmpty ? $0.id : $0.name } ?? ""
        var choices = [AgentChoice(id: "", name: "Default", note: defaultName)]
        // A set keeps a list of thousands of models linear; "" is Default.
        var seen: Set<String> = [""]
        for model in list.models where seen.insert(model.id).inserted {
            choices.append(AgentChoice(id: model.id, name: model.name.isEmpty ? model.id : model.name, note: model.note))
        }
        if !current.isEmpty, !seen.contains(current) {
            choices.append(AgentChoice(id: current, name: current, note: notListed))
        }
        return choices
    }

    /// The list of an agent that has none to give: "Default" alone. An
    /// engine before 25 Nov 2026 refuses `list_models` for Claude Code with
    /// `FAILED_PRECONDITION` (the app had its own list then).
    public static let defaultOnly: BNModelList = {
        var model = BNModelChoice()
        model.name = "Default"
        model.isDefault = true
        var list = BNModelList()
        list.models = [model]
        return list
    }()

    /// What a failed `list_models` of a chat or an entry of `kind` leaves in
    /// the picker: `defaultOnly` for Claude Code refused with
    /// `FAILED_PRECONDITION` (an older engine: no error to show); else `nil`,
    /// the error shows.
    public static func list(after error: any Error, kind: BNAgentKind) -> BNModelList? {
        guard kind == .claude, let refused = error as? CommandError, refused.code == .failedPrecondition else { return nil }
        return defaultOnly
    }

    /// What a failed `list_models { agent_id }` leaves: an engine before 25
    /// Nov 2026 knows no `agent_id` and looks for a chat with an empty ID,
    /// `NOT_FOUND` ("no chat"); any entry then offers "Default" alone, with
    /// no error. Else as `list(after:kind:)`.
    public static func entryList(after error: any Error, kind: BNAgentKind) -> BNModelList? {
        if let refused = error as? CommandError, refused.code == .notFound { return defaultOnly }
        return list(after: error, kind: kind)
    }

    /// The choices of the effort picker of a chat with `effort`, in order:
    /// "Default" (`id` "", `note` ""); one for each text of `efforts`, in
    /// order, each once, with `effortName` as its `name` and `note` "";
    /// and, when `current` is not empty and not in `efforts`, one more with
    /// `id` `current`, `name` `effortName(current)` and `note` `notListed`.
    public static func efforts(_ efforts: [String], current: String) -> [AgentChoice] {
        var choices = [AgentChoice(id: "", name: "Default", note: "")]
        // "" is the Default choice already.
        var seen: Set<String> = [""]
        for effort in efforts where seen.insert(effort).inserted {
            choices.append(AgentChoice(id: effort, name: effortName(effort), note: ""))
        }
        if !seen.contains(current) {
            choices.append(AgentChoice(id: current, name: effortName(current), note: notListed))
        }
        return choices
    }

    /// The name of an effort: "Default" for "", "Extra high" for "xhigh",
    /// any other text with its first letter in upper case ("max" is "Max",
    /// "ultra" is "Ultra"). The host's lists hold only ids.
    public static func effortName(_ effort: String) -> String {
        if effort.isEmpty { return "Default" }
        if effort == "xhigh" { return "Extra high" }
        return effort.prefix(1).uppercased() + effort.dropFirst()
    }

    /// What the model picker shows: "Default" for an empty `modelID`; the
    /// name of the model of `list` with that `id` (its `id` when the name is
    /// empty); else `name(modelID)`.
    public static func label(modelID: String, list: BNModelList?) -> String {
        if modelID.isEmpty { return "Default" }
        if let model = list?.models.first(where: { $0.id == modelID }) {
            return model.name.isEmpty ? model.id : model.name
        }
        return name(modelID)
    }

    /// The name of a model id that no list names. The form
    /// `claude-<family>-<major>`, `claude-<family>-<major>-<minor>`, or one
    /// of the two with `-<date>` at its end, that the agent reports for a
    /// turn: the parts are what is between the "-". The family is only
    /// letters. Major and minor are 1 or 2 digits each. The date is 8
    /// digits. It gives the family with its first letter in upper case, a
    /// space, and "<major>.<minor>" or "<major>": `claude-opus-5-5` "Opus
    /// 5.5", `claude-haiku-4-5-20251001` "Haiku 4.5",
    /// `claude-sonnet-4-20250514` "Sonnet 4". "" is "Default". Any other
    /// text: as it is.
    public static func name(_ modelID: String) -> String {
        if modelID.isEmpty { return "Default" }
        let parts = modelID.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, parts[0] == "claude" else { return modelID }
        var core = parts
        if core.count >= 4, let last = core.last, last.count == 8, last.allSatisfy(\.isNumber) {
            core.removeLast()
        }
        guard core.count == 3 || core.count == 4 else { return modelID }
        let family = core[1]
        let major = core[2]
        guard !family.isEmpty, family.allSatisfy(\.isLetter), (1...2).contains(major.count), major.allSatisfy(\.isNumber) else { return modelID }
        var result = String(family.prefix(1)).uppercased() + String(family.dropFirst()) + " " + major
        if core.count == 4 {
            let minor = core[3]
            guard (1...2).contains(minor.count), minor.allSatisfy(\.isNumber) else { return modelID }
            result += "." + minor
        }
        return result
    }

    /// The text that the menu shows in the place of the models, or `nil`
    /// when it shows models (CONTRACTS-5.md 18.2):
    /// - `.failed(message)`: the message; "<agentName> lists no model for
    ///   this account." when the message is empty;
    /// - `.loaded` with no model: "<agentName> lists no model for this account.";
    /// - `.loading` and `.loaded` with models: `nil`.
    ///
    /// An empty `agentName` reads "The agent".
    public static func problem(_ state: ModelPickerState, agentName: String) -> String? {
        let none = "\(agentName.isEmpty ? "The agent" : agentName) lists no model for this account."
        switch state {
        case .loading: return nil
        case .loaded(let list): return list.models.isEmpty ? none : nil
        case .failed(let message): return message.isEmpty ? none : message
        }
    }

    /// What the account chip of a chat without `account` shows (18.2): "Own
    /// login" for "a" and for ""; "Provider <p>" for "provider:<p>" (a
    /// Codex entry with a model provider, CONTRACTS-5.md 13.1); else
    /// `ChatAccounts.label(account)`.
    public static func accountLabel(_ account: String) -> String {
        if account.isEmpty || account == "a" { return "Own login" }
        let prefix = "provider:"
        if account.hasPrefix(prefix), account.count > prefix.count {
            return "Provider \(account.dropFirst(prefix.count))"
        }
        return ChatAccounts.label(account)
    }
}
