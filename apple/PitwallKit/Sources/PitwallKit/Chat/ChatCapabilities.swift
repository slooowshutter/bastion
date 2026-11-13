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
}

/// What the model picker knows of the list of the engine.
public enum ModelPickerState: Equatable, Sendable {
    /// `list_models` is on its way.
    case loading
    /// The answer of `list_models`.
    case loaded(PWModelList)
    /// The command failed: the message of the host (`CommandError.message`).
    case failed(String)
}

public enum ModelChoices {
    /// The note of a choice that the agent does not list.
    public static let notListed = "Not in the list of the agent"

    /// The choices of the model picker of a chat with `model_list`, in order:
    ///
    /// 1. "Default": `id` "", `name` "Default", and as its `note` the name
    ///    of the first model of `list` with `is_default` (its `name`, or its
    ///    `id` when the name is empty); "" when none has it.
    /// 2. One for each model of `list.models`, in order: `id` = its `id`,
    ///    `name` = its `name` (its `id` when the name is empty), `note` "".
    ///    A model whose `id` came before is left out.
    /// 3. When `current` is not empty and no model has that `id` (the owner
    ///    named it by hand): one more, `id` and `name` = `current`, `note`
    ///    `notListed`.
    public static func models(_ list: PWModelList, current: String) -> [AgentChoice] {
        let defaultModel = list.models.first(where: \.isDefault)
        let defaultName = defaultModel.map { $0.name.isEmpty ? $0.id : $0.name } ?? ""
        var choices = [AgentChoice(id: "", name: "Default", note: defaultName)]
        // A set keeps a list of thousands of models linear.
        var seen: Set<String> = []
        for model in list.models where seen.insert(model.id).inserted {
            choices.append(AgentChoice(id: model.id, name: model.name.isEmpty ? model.id : model.name, note: ""))
        }
        if !current.isEmpty, !seen.contains(current) {
            choices.append(AgentChoice(id: current, name: current, note: notListed))
        }
        return choices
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

    /// The name of an effort: the name of `AgentModels.efforts` for that
    /// `id` ("" is "Default", "xhigh" is "Extra high"); any other text with
    /// its first letter in upper case ("ultra" is "Ultra", "minimal" is
    /// "Minimal").
    public static func effortName(_ effort: String) -> String {
        if let choice = AgentModels.efforts.first(where: { $0.id == effort }) { return choice.name }
        guard let first = effort.first else { return effort }
        return first.uppercased() + effort.dropFirst()
    }

    /// What the model picker shows for a chat with `model_list`: "Default"
    /// for an empty `modelID`; the name of the model of `list` with that
    /// `id` (its `id` when the name is empty); else `AgentModels.name(modelID)`.
    public static func label(modelID: String, list: PWModelList?) -> String {
        if modelID.isEmpty { return "Default" }
        if let model = list?.models.first(where: { $0.id == modelID }) {
            return model.name.isEmpty ? model.id : model.name
        }
        return AgentModels.name(modelID)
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
