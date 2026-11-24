import AppKit
import Combine
import OSLog
import PitwallKit
import SwiftUI

// Card A939. The Chat page of the Settings window: the web's rows of the
// section `chat` (testing-ui/app/variants/v11-settings.ts, drawn by `Rows` and
// `SettingRow` of v11-palette.tsx), and `ChatSettings`, the store of their
// values that the chat reads: the key that sends a message (`ComposerView`),
// the thought line, the tool groups open or closed, and the times
// (`ChatListView`).
//
// Card A951: "Model" and "Effort", the model and the effort that a new chat
// starts with (`ChatController.newChat` passes them to `create_chat`), with
// the choices of the composer's menus and "The agent's default" first.
//
// Left out, as the card says for a setting whose behavior the app does not
// have: "Credit the agent in commits" (neither the app nor the engine adds or
// removes that line: Claude Code itself does).

extension SettingsPage {
    static let chat = chatPage(settings: nil)

    /// The Chat page on `settings`; nil: the app's (`ChatSettings.shared`). A test gives a store of its own.
    static func chatPage(settings: ChatSettings?) -> SettingsPage {
        SettingsPage(
            id: .chat, label: "Chat", glyph: .messageSquare, category: "Chat",
            rows: { _ in ChatSetting.all.map(\.row) },
            view: { model in AnyView(ChatPageView(model: model, settings: settings ?? .shared)) },
            results: { model, found in
                let ids = Set(found.map(\.id))
                let rows = ChatSetting.all.filter { ids.contains($0.id) }
                return AnyView(ChatRowList(model: model, settings: settings ?? .shared, rows: rows, headings: false))
            },
            store: { _ in settings ?? .shared })
    }
}

/// One row of the Chat page: the web's `Setting` of the section `chat`.
struct ChatSetting: Identifiable, Hashable, Sendable {
    enum Control: Hashable, Sendable {
        /// Two choices side by side (the web's `Segmented`).
        case segmented
        /// On or off (the web's `Switch`): the value is "true" or "false".
        case toggle
        /// One of many in a menu (the web's `Select`, `MenuField`).
        case menu
    }

    /// The web's id, as `chat.times`.
    let id: String
    /// The heading it sits under.
    let group: String
    let label: String
    var description: String?
    /// More words that find it.
    var keywords = ""
    let control: Control
    /// The choices of a segmented row.
    var choices: [ThemeChoice] = []
    /// The web's initial value.
    let initial: String

    /// Where its value is saved: `settings.chat.<name>`.
    var key: String { "settings.\(id)" }

    var row: SettingsPage.Row {
        SettingsPage.Row(id: id, label: label, description: description, keywords: keywords)
    }

    /// True for a value the row can hold.
    func takes(_ value: String) -> Bool {
        switch control {
        case .segmented, .menu: return choices.contains { $0.value == value }
        case .toggle: return value == "true" || value == "false"
        }
    }

    /// Card A951. The first choice of "Model" and "Effort": nothing is sent, the agent uses its own.
    static let agentsDefault = ThemeChoice(value: "", label: "The agent's default")

    /// Card A951. The model of a new chat: the choices of the composer's model menu for Claude Code
    /// (`AgentModels.models`, its "Default" being the first choice here).
    static let model = ChatSetting(
        id: "chat.model", group: "New messages", label: "Model", keywords: "claude opus sonnet fable haiku", control: .menu,
        choices: [agentsDefault] + AgentModels.models.filter { !$0.id.isEmpty }.map { ThemeChoice(value: $0.id, label: $0.name, note: $0.note) },
        initial: "")
    /// Card A951. The effort of a new chat: the choices of the composer's effort menu (`AgentModels.efforts`).
    /// The web's words also hold "reasoning", which finds "What the agent thought" alone here (card A939).
    static let effort = ChatSetting(
        id: "chat.effort", group: "New messages", label: "Effort", description: "More effort thinks longer before it acts.",
        keywords: "thinking", control: .menu,
        choices: [agentsDefault] + AgentModels.efforts.filter { !$0.id.isEmpty }.map { ThemeChoice(value: $0.id, label: $0.name) }, initial: "")

    static let send = ChatSetting(
        id: "chat.send", group: "New messages", label: "Send with", keywords: "enter return keyboard", control: .segmented,
        choices: [ThemeChoice(value: "enter", label: "Return"), ThemeChoice(value: "cmd", label: "⌘ Return")], initial: "enter")
    // The web's line reads "Thought for 12s."; the Mac's reads "Thought.", with no time: the words say what it shows.
    static let thinking = ChatSetting(
        id: "chat.thinking", group: "What a chat shows", label: "What the agent thought",
        description: "The short line that starts with “Thought”.", keywords: "thinking reasoning", control: .toggle, initial: "true")
    static let toolsOpen = ChatSetting(
        id: "chat.toolsOpen", group: "What a chat shows", label: "Open tool groups",
        description: "Show each file read, search and command without a click.", control: .toggle, initial: "false")
    static let times = ChatSetting(id: "chat.times", group: "What a chat shows", label: "Times and durations", control: .toggle, initial: "true")

    /// Every row, in the web's order.
    static let all = [model, effort, send, thinking, toolsOpen, times]
}

private let chatSettingsLogger = Logger(subsystem: "pitwall", category: "settings.chat")

/// The values of the Chat page, saved in `UserDefaults` under `settings.chat.<name>`, the web's initial
/// values when nothing is saved. Read from memory: a change is seen at once by what reads it, and posts
/// `didChange` with the store as its object.
@MainActor
final class ChatSettings: ObservableObject {
    static let didChange = Notification.Name("pitwall.chatSettings.didChange")

    /// The app's: the person's defaults in the app bundle; anywhere else (a test, `swift run`, `--fixture`,
    /// `--root`) in memory only (card A944: `SettingsDefaults`), so nothing is read from or left in the person's
    /// defaults, and no file is left behind.
    static let shared = ChatSettings(defaults: SettingsDefaults.app())

    private let defaults: UserDefaults
    private var values: [String: String] = [:]
    private(set) var modelCatalog: [NewChatModel] = []

    func setModelCatalog(_ choices: [NewChatModel]) {
        guard modelCatalog != choices else { return }
        objectWillChange.send()
        modelCatalog = choices
    }

    var modelChoices: [ThemeChoice] {
        var result = ChatSetting.model.choices + [ThemeChoice(value: "codex/", label: "Codex default")]
        for choice in modelCatalog where choice.agent != "claude" && !result.contains(where: { $0.value == choice.id }) {
            result.append(ThemeChoice(value: choice.id, label: choice.name, note: choice.agentName))
        }
        let saved = value(of: .model)
        if !result.contains(where: { $0.value == saved }) {
            result.append(ThemeChoice(value: saved, label: defaults.string(forKey: "settings.chat.modelName") ?? newChatModel))
        }
        return result
    }

    /// Card A1201. Where `opensStartSteps` is saved. It is no row of the page: the head of the steps sets it.
    static let startStepsKey = "settings.chat.startStepsOpen"

    /// Card A1201 (CONTRACTS-12.md 8.4). The steps of a start that runs show open: the owner opened them once,
    /// and the next starts show them open, until he closes them. Closed at first.
    private(set) var opensStartSteps: Bool

    /// A saved value that the row cannot hold (a choice no longer offered) is logged, and the initial one is used.
    init(defaults: UserDefaults) {
        self.defaults = defaults
        for setting in ChatSetting.all {
            values[setting.id] = Self.saved(setting, in: defaults) ?? setting.initial
        }
        let saved = defaults.object(forKey: Self.startStepsKey)
        if saved != nil, !(saved is Bool) {
            chatSettingsLogger.error("\(Self.startStepsKey, privacy: .public) holds \(String(describing: saved), privacy: .public): the steps start closed")
        }
        opensStartSteps = saved as? Bool ?? false
    }

    /// Card A1201. Sets and saves `opensStartSteps`, and posts `didChange` when it changed.
    func setOpensStartSteps(_ open: Bool) {
        guard open != opensStartSteps else { return }
        objectWillChange.send()
        opensStartSteps = open
        defaults.set(open, forKey: Self.startStepsKey)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private static func saved(_ setting: ChatSetting, in defaults: UserDefaults) -> String? {
        guard let object = defaults.object(forKey: setting.key) else { return nil }
        let value: String? =
            switch setting.control {
            case .toggle: (object as? Bool).map { $0 ? "true" : "false" }
            case .segmented, .menu: (object as? String).flatMap {
                setting.takes($0) || (setting.id == ChatSetting.model.id && $0.contains("/") && !$0.hasPrefix("/")) ? $0 : nil
            }
            }
        if value == nil {
            chatSettingsLogger.error("\(setting.key, privacy: .public) holds \(String(describing: object), privacy: .public): the initial value is used")
        }
        return value
    }

    /// The value of a row: a choice's value, or "true" or "false".
    func value(of setting: ChatSetting) -> String {
        values[setting.id] ?? setting.initial
    }

    /// Sets and saves a row's value. False, and nothing changes, for a value the row cannot hold.
    @discardableResult
    func set(_ setting: ChatSetting, to value: String) -> Bool {
        guard setting.takes(value) || (setting.id == ChatSetting.model.id && modelChoices.contains { $0.value == value }) else { return false }
        guard value != self.value(of: setting) else { return true }
        objectWillChange.send()
        values[setting.id] = value
        switch setting.control {
        case .toggle: defaults.set(value == "true", forKey: setting.key)
        case .segmented, .menu: defaults.set(value, forKey: setting.key)
        }
        if setting.id == ChatSetting.model.id, let choice = modelCatalog.first(where: { $0.id == value }) {
            defaults.set(choice.name, forKey: "settings.chat.modelName")
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return true
    }

    /// Card A951. The model a new chat starts with; empty: the agent's default.
    var newChatModel: String { NewChatModel.selection(value(of: .model)).model }
    var newChatAgent: String? {
        let value = value(of: .model)
        return value.isEmpty ? nil : NewChatModel.selection(value).agent
    }
    /// Card A951. The effort a new chat starts with; empty: the agent's default.
    var newChatEffort: String { value(of: .effort) }

    /// ⌘ Return sends a message, and Return adds a line.
    var sendsWithCommand: Bool { value(of: .send) == "cmd" }
    /// The line of what the agent thought is in the chat.
    var showsThinking: Bool { value(of: .thinking) == "true" }
    /// A group of tool calls is open until a click closes it.
    var opensTools: Bool { value(of: .toolsOpen) == "true" }
    /// The time under a message and the line of the model, time and duration under an answer.
    var showsTimes: Bool { value(of: .times) == "true" }
}

/// Card A944. "Restore the defaults" puts the web's values back; an open chat and its composer follow at once
/// (`didChange`).
extension ChatSettings: SettingsStore {
    var isChanged: Bool { ChatSetting.all.contains { value(of: $0) != $0.initial } }

    func restore() {
        for setting in ChatSetting.all { set(setting, to: setting.initial) }
    }
}

/// The page: its title, then its rows under their headings (the web's `Rows` with `top`: no space above the first).
private struct ChatPageView: View {
    @ObservedObject var model: SettingsModel
    let settings: ChatSettings

    var body: some View {
        SettingsPane(model: model, title: "Chat") {
            ChatRowList(model: model, settings: settings, rows: ChatSetting.all, headings: true)
        }
    }
}

/// Rows, under the headings of their groups when `headings`.
private struct ChatRowList: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: ChatSettings
    let rows: [ChatSetting]
    let headings: Bool

    /// The rows in runs of one group, in order.
    private var groups: [(name: String, rows: [ChatSetting])] {
        var groups: [(name: String, rows: [ChatSetting])] = []
        for row in rows {
            if let last = groups.indices.last, groups[last].name == row.group {
                groups[last].rows.append(row)
            } else {
                groups.append((row.group, [row]))
            }
        }
        return groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if headings {
                    SettingsHeading(title: group.name, tokens: model.tokens, first: index == 0) { EmptyView() }
                }
                ForEach(group.rows) { row in
                    ChatRowView(model: model, settings: settings, row: row).settingsRow(row.id, model: model)
                }
            }
        }
    }
}

/// One row (`SettingRow`): its name and what it does on the left, its control on the right.
private struct ChatRowView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: ChatSettings
    let row: ChatSetting

    var body: some View {
        let tokens = model.tokens
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                if let description = row.description {
                    Text(description)
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                        .padding(.top, SettingsMetrics.descriptionGap)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }

    @ViewBuilder private var control: some View {
        let value = settings.value(of: row)
        switch row.control {
        case .segmented:
            SegmentedControl(choices: row.choices, value: value, label: row.label, tokens: model.tokens) { settings.set(row, to: $0) }
        case .toggle:
            SettingsSwitch(on: value == "true", label: row.label) { settings.set(row, to: $0 ? "true" : "false") }
        case .menu:
            MenuField(choices: row.id == ChatSetting.model.id ? settings.modelChoices : row.choices,
                      value: value, label: row.label, tokens: model.tokens) { settings.set(row, to: $0) }
        }
    }
}
