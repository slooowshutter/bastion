import PitwallKit
import SwiftUI

// Card A949. The tools of an organization on the Account page: what the
// organization's sheet showed in its "Tools" tab (CONTRACTS-4.md 11.2, card
// A408), drawn as the page's rows. The list is the last chat's of the
// organization that was read (`AppModel.organizationToolsModel`), in the
// groups of 11.1: "Built-in", "Pitwall", then each outside server. A change
// sends `set_tool_state` for the organization, with no workspace, as the tab
// sent it; the list shows the new state once the host has it.

/// "Tools": its groups and rows.
struct AccountTools: View {
    let content: AccountPageContent
    let source: AccountSource
    let ref: OrganizationRef
    let tokens: StyleTokens
    let heading: Bool

    var body: some View {
        if let model = content.tools {
            let rows = Self.shown(model)
            VStack(alignment: .leading, spacing: 0) {
                if heading {
                    SettingsHeading(title: AccountRow.tools.label, tokens: tokens) {
                        Text("For every workspace of \(content.name)").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.noteFont)
                    }
                    .background(AccountMark(id: OrganizationSettingsID.tools))
                }
                Text(AccountRow.tools.description + (Self.hasNoTool(model) ? " They show once a chat of \(content.name) has started." : ""))
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.bottom, AccountMetrics.toolPadding)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    switch row {
                    case .group(let title, let dot, let entry):
                        AccountToolGroup(
                            title: title, dot: dot, entry: entry, unknown: entry.map { model.unknownKeys.contains($0.key) } ?? false,
                            enabled: content.connected, tokens: tokens
                        ) { source.setTool($0, $1, ref) }
                        if title == "Built-in", !model.tools.builtinKnown {
                            AccountToolWords(text: "The agent did not report its tools yet.", id: ToolsDrawerID.notReported, tokens: tokens)
                        }
                    case .subHead(let server):
                        Text(server)
                            .foregroundStyle(AgentsMetrics.mute(tokens))
                            .text(tokens, SettingsMetrics.descriptionFont)
                            .padding(.top, AccountMetrics.toolPadding)
                            .accessibilityIdentifier(ToolsDrawerID.subHead(server))
                    case .tool(let entry):
                        AccountToolRow(entry: entry, unknown: model.unknownKeys.contains(entry.key), enabled: content.connected, tokens: tokens) {
                            source.setTool($0, $1, ref)
                        }
                    }
                }
                if model.tools.cut {
                    AccountToolWords(text: "Some tools are not shown: the list is too long.", id: ToolsDrawerID.cut, tokens: tokens)
                }
            }
            // The list of one of the organization's chats is read when the section shows.
            .onAppear { source.readTools(ref) }
        }
    }

    /// The rows of the model, with a group of no tool left out ("Built-in" stays while the agent has not said).
    static func shown(_ model: ToolsDrawerModel) -> [ToolsDrawerRow] {
        let rows = model.rows
        return rows.enumerated().compactMap { index, row in
            guard case .group(let title, _, let entry) = row, entry == nil else { return row }
            if title == "Built-in", !model.tools.builtinKnown { return row }
            let next = rows.dropFirst(index + 1).first
            switch next {
            case .tool?, .subHead?: return row
            default: return nil
            }
        }
    }

    private static func hasNoTool(_ model: ToolsDrawerModel) -> Bool {
        !model.tools.tools.contains { $0.origin == .builtIn || $0.origin == .engine || $0.origin == .agentMcp }
    }
}

/// The values of a tool's menu (`ToolsDrawerID`), with the state each one sends.
private enum AccountToolChoice {
    static let unknown = "unknown"

    static func state(_ value: String) -> PWToolState? {
        switch value {
        case ToolsDrawerID.on, ToolsDrawerID.askEachTime: .on
        case ToolsDrawerID.always: .always
        case ToolsDrawerID.off: .off
        default: nil
        }
    }

    /// The menu of a tool that asks before each call: "Ask each time", "Always", "Off".
    static let asking = [
        ProjectsMenuChoice(value: ToolsDrawerID.askEachTime, label: "Ask each time"), ProjectsMenuChoice(value: ToolsDrawerID.always, label: "Always"),
        ProjectsMenuChoice(value: ToolsDrawerID.off, label: "Off"),
    ]

    /// The menu of a row whose state at the organization's scope is not known (it was read for one workspace).
    static func unknownChoices(asks: Bool) -> [ProjectsMenuChoice] {
        [ProjectsMenuChoice(value: unknown, label: "Not known", note: "Set for one workspace")]
            + (asks ? asking : [ProjectsMenuChoice(value: ToolsDrawerID.on, label: "On"), ProjectsMenuChoice(value: ToolsDrawerID.off, label: "Off")])
    }

    static func value(_ state: PWToolState) -> String {
        switch state {
        case .always: ToolsDrawerID.always
        case .off: ToolsDrawerID.off
        default: ToolsDrawerID.askEachTime
        }
    }
}

/// The control of an entry: a switch, the menu of a tool that asks, the menu of a state not known, or a lock.
private struct AccountToolControl: View {
    let entry: PWToolEntry
    let unknown: Bool
    let enabled: Bool
    let tokens: StyleTokens
    let set: (String, PWToolState) -> Void

    var body: some View {
        Group {
            if entry.key.isEmpty {
                EmptyView()
            } else if entry.locked {
                HStack(spacing: 6) {
                    AccountLock(color: Color(tokens.soft))
                    Text(entry.state == .off ? "Off" : "Always on").foregroundStyle(Color(tokens.soft)).text(tokens, AccountMetrics.asideFont).fixedSize()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(ToolsDrawerID.lock(entry.key))
            } else if unknown {
                ProjectMenuField(
                    id: ToolsDrawerID.choose(entry.key), choices: AccountToolChoice.unknownChoices(asks: entry.asks), value: AccountToolChoice.unknown,
                    label: entry.name, tokens: tokens
                ) { value in
                    if let state = AccountToolChoice.state(value) { set(entry.key, state) }
                }
                .disabled(!enabled)
            } else if entry.asks || entry.state == .always {
                ProjectMenuField(
                    id: ToolsDrawerID.menu(entry.key), choices: AccountToolChoice.asking, value: AccountToolChoice.value(entry.state), label: entry.name,
                    tokens: tokens
                ) { value in
                    if let state = AccountToolChoice.state(value), state != entry.state { set(entry.key, state) }
                }
                .disabled(!enabled)
            } else {
                ProjectsSwitch(id: ToolsDrawerID.toggle(entry.key), on: entry.state != .off, label: entry.name, enabled: enabled) { on in
                    set(entry.key, on ? .on : .off)
                }
                .frame(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
            }
        }
        .opacity(enabled || entry.locked ? 1 : SettingsMetrics.offAlpha)
    }
}

/// The head of a group: a server's dot and name, and the switch of the whole server.
private struct AccountToolGroup: View {
    let title: String
    let dot: ToolsDot?
    let entry: PWToolEntry?
    let unknown: Bool
    let enabled: Bool
    let tokens: StyleTokens
    let set: (String, PWToolState) -> Void

    var body: some View {
        HStack(spacing: SettingsMetrics.rowSpacing) {
            HStack(spacing: AccountMetrics.dotSpacing) {
                if let dot {
                    AccountDot(color: Self.color(dot, tokens)).accessibilityIdentifier(ToolsDrawerID.dot(title))
                }
                // Quieter than the section's heading: the group names what follows it.
                Text(title).foregroundStyle(Color(tokens.soft)).lineLimit(1).text(tokens, SettingsMetrics.descriptionFont, .medium, leading: SettingsMetrics.labelLeading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(ToolsDrawerID.group(title))
            if let entry {
                AccountToolControl(entry: entry, unknown: unknown, enabled: enabled, tokens: tokens, set: set)
            }
        }
        .padding(.top, AccountMetrics.toolGroupTop)
        .padding(.bottom, AccountMetrics.toolPadding / 2)
    }

    static func color(_ dot: ToolsDot, _ tokens: StyleTokens) -> Color {
        switch dot {
        case .ok: Color(AccountMetrics.green)
        case .warn: Color(AgentsMetrics.amber)
        case .del: Color(AgentsMetrics.red)
        case .faint: AgentsMetrics.mute(tokens)
        }
    }
}

/// One tool: its name, what it does, why it is not offered or why its state is not known; its control.
private struct AccountToolRow: View {
    let entry: PWToolEntry
    let unknown: Bool
    let enabled: Bool
    let tokens: StyleTokens
    let set: (String, PWToolState) -> Void

    var body: some View {
        let quiet = !entry.offered
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.shortName(entry))
                    .font(tokens.mono(AgentsMetrics.monoFont))
                    .foregroundStyle(quiet ? AgentsMetrics.mute(tokens) : Color(tokens.text))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(height: SettingsMetrics.labelLeading)
                if !entry.description_p.isEmpty {
                    Text(entry.description_p)
                        .foregroundStyle(AgentsMetrics.mute(tokens))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .text(tokens, SettingsMetrics.descriptionFont, leading: AccountMetrics.lineLeading)
                        .accessibilityIdentifier(ToolsDrawerID.description(entry.key))
                }
                if quiet || entry.key.isEmpty, !entry.why.isEmpty {
                    Text(entry.why)
                        .foregroundStyle(Color(AgentsMetrics.amber))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont, leading: AccountMetrics.lineLeading)
                        .accessibilityIdentifier(ToolsDrawerID.why(entry.key))
                }
                if unknown, !entry.locked {
                    Text("Set for one workspace: its state for the whole organization is not known.")
                        .foregroundStyle(AgentsMetrics.mute(tokens))
                        .text(tokens, SettingsMetrics.descriptionFont, leading: AccountMetrics.lineLeading)
                        .accessibilityIdentifier(ToolsDrawerID.unknown(entry.key))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            AccountToolControl(entry: entry, unknown: unknown, enabled: enabled, tokens: tokens, set: set)
        }
        .padding(.vertical, AccountMetrics.toolPadding)
        .accessibilityIdentifier(ToolsDrawerID.row(entry.key))
    }
}

extension AccountToolRow {
    /// The name under its group's head, as the Tools drawer shows it: `mcp__pitwall__<server>__<tool>`,
    /// `mcp__pitwall__<tool>` and `mcp__<server>__<tool>` show `<tool>`; any other name stays whole.
    static func shortName(_ entry: PWToolEntry) -> String {
        let prefix: String? =
            switch entry.origin {
            case .engine: "mcp__pitwall__"
            case .outside: "mcp__pitwall__\(entry.server)__"
            case .agentMcp: "mcp__\(entry.server)__"
            default: nil
            }
        guard let prefix, entry.name.hasPrefix(prefix), entry.name.count > prefix.count else { return entry.name }
        return String(entry.name.dropFirst(prefix.count))
    }
}

/// A quiet line among the tools.
private struct AccountToolWords: View {
    let text: String
    let id: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(AgentsMetrics.mute(tokens))
            .text(tokens, SettingsMetrics.descriptionFont)
            .padding(.vertical, AccountMetrics.toolPadding)
            .accessibilityIdentifier(id)
    }
}
