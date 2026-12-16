import AppKit
import BastionKit
import SwiftUI

// Card A1202. The section "What each agent loads" of the Agents page
// (CONTRACTS-12.md 9.7), in the page's look (A948): its heading and the
// pickers, then the MCP servers grouped by source (Bastion's own list first,
// unchanged), the plugins, the skills and the hooks of the agent chosen.

/// The lengths of the section, beside `AgentsMetrics`.
enum AgentLoadsMetrics {
    /// A group's title (`text-[12.5px] font-medium`), above its rows (`pt-4 pb-0.5`).
    static let groupFont: CGFloat = 12.5
    static let groupTop: CGFloat = 16
    static let groupBottom: CGFloat = 2
    /// The pickers under the heading (`pt-1.5 gap-2`), the line of state under them (`pt-2.5`).
    static let pickersTop: CGFloat = 6
    static let stateTop: CGFloat = 10
    /// A line of a skill in a folder of its own (`py-1`), a folder and a name in mono `text-[12px]`.
    static let itemPadding: CGFloat = 4
    static let folderFont: CGFloat = 12
    /// The label column of a source of skills or hooks (`w-[240px]`), the space between the lines of its names
    /// (`leading-[22px]`), and the label column of a plugin's parts (`w-[84px]`).
    static let sourceLabel: CGFloat = 240
    static let namesSpacing: CGFloat = 4
    static let namesGap: CGFloat = 10
    static let partLabel: CGFloat = 84
    /// The folder of a source's skills, under their names.
    static let folderTop: CGFloat = 6
    /// The chevron of a count that opens its names.
    static let chevron: CGFloat = 8.5
    static let partsTop: CGFloat = 8
    static let partsSpacing: CGFloat = 4
    /// The box that asks for a pasted address, under its row.
    static let pasteTop: CGFloat = 10
}

/// The section, for the host the page shows. `bastion`: the group of Bastion's own servers (the page's list).
struct AgentLoadsSection<Bastion: View>: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let bastionCount: Int
    @ViewBuilder var bastion: () -> Bastion

    var body: some View {
        let choices = loads.choices
        let keys = loads.keys
        let agent = keys.flatMap { choices?.agent($0.inventory.agent) }
        let agentName = agent?.name ?? "the agent"
        let folderName = keys.flatMap { keys in choices?.workspaces.first { $0.id == keys.inventory.workspaceID }?.name } ?? ""
        let shown = loads.inventory.map { AgentLoadsShown.of($0, agentName: agentName, folderName: folderName) }
        VStack(alignment: .leading, spacing: 0) {
            AgentsHeading(title: "What each agent loads", aside: choices.map { "on \($0.hostName)" } ?? "", tokens: tokens)
            if let choices, let keys {
                AgentLoadsPickers(tokens: tokens, loads: loads, choices: choices, keys: keys)
                AgentLoadsStateLine(tokens: tokens, loads: loads, agentName: agentName, isClaude: agent?.kind == .claude, hostName: choices.hostName)
            }
            // Before the agent is read, Bastion's group says its own count: the heading says none.
            AgentsHeading(title: "MCP servers", aside: shown.map { "\(bastionCount + $0.serverCount) for \(agentName)" } ?? "", tokens: tokens)
            bastion()
            if shown == nil, loads.reading {
                AgentLoadsEmpty(text: "The servers of \(agentName)'s own settings, of its plugins and of claude.ai show here once read.", tokens: tokens)
                    .padding(.top, AgentLoadsMetrics.groupTop - AgentsMetrics.formRowPadding)
            }
            if let keys, let shown {
                let revision = loads.switchRevision
                Group {
                    if !shown.servers.isEmpty, let choices {
                        Text("Changes apply to all accounts and folders for \(agentName) on \(choices.hostName) from the next prompt.")
                            .foregroundStyle(AgentsMetrics.mute(tokens))
                            .text(tokens, SettingsMetrics.descriptionFont)
                    }
                    ForEach(shown.servers) { group in
                        AgentLoadsServerGroup(tokens: tokens, loads: loads, keys: keys, group: group, revision: revision)
                    }
                    if shown.servers.isEmpty {
                        AgentLoadsEmpty(text: "\(agentName) has no MCP server of its own here.", tokens: tokens)
                    }
                    if agent?.kind == .claude || !shown.plugins.isEmpty {
                        AgentLoadsPlugins(tokens: tokens, loads: loads, keys: keys, plugins: shown.plugins, syncedOn: shown.syncedOn)
                    }
                    AgentsHeading(title: "Skills", aside: AgentLoadsShown.count(shown.skills.reduce(0) { $0 + $1.items.count }, "skill"), tokens: tokens)
                    if shown.skills.isEmpty {
                        AgentLoadsEmpty(text: "\(agentName) has no skill here.", tokens: tokens)
                    }
                    ForEach(shown.skills) { group in
                        AgentLoadsSkillGroup(tokens: tokens, group: group)
                    }
                    if agent?.kind == .claude || !shown.hooks.isEmpty {
                        AgentsHeading(title: "Hooks", aside: AgentLoadsShown.count(shown.hooks.reduce(0) { $0 + $1.items.count }, "hook"), tokens: tokens)
                        if shown.hooks.isEmpty {
                            AgentLoadsEmpty(text: "\(agentName) runs no hook here.", tokens: tokens)
                        }
                        ForEach(shown.hooks) { group in
                            AgentLoadsHookRow(tokens: tokens, group: group)
                        }
                    }
                }
                // Card A948b's rule: nothing drawn for one host and keys passes to others.
                .id(keys)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            loads.retireCopy()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if (note.object as? NSWindow)?.windowController is SettingsWindowController { loads.retireCopy() }
        }
    }
}

/// The agent, the account and the folder, and "Refresh".
private struct AgentLoadsPickers: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let choices: AgentLoadsState.Choices
    let keys: AgentLoadsState.Keys

    var body: some View {
        let agentID = keys.inventory.agent
        let agents = choices.agents.map { ThemeChoice(value: $0.id, label: $0.name) }
        let accounts = choices.accounts(of: agentID).map { ThemeChoice(value: $0, label: ChatAccounts.label($0.isEmpty ? "a" : $0)) }
        let folders =
            [ThemeChoice(value: "", label: "All projects")]
            + choices.workspaces(with: keys.inventory.account, of: agentID).map { ThemeChoice(value: $0.id, label: $0.name) }
        HStack(spacing: AgentsMetrics.buttonSpacing) {
            if !agents.isEmpty {
                MenuField(choices: agents, value: agentID, label: "Agent", tokens: tokens) { loads.chooseAgent($0) }
            }
            MenuField(choices: accounts, value: keys.inventory.account, label: "Account", tokens: tokens) { loads.chooseAccount($0) }
            MenuField(choices: folders, value: keys.inventory.workspaceID, label: "Project", tokens: tokens) { loads.chooseWorkspace($0) }
            Spacer(minLength: 0)
            AgentsButton(title: "Refresh", isEnabled: !loads.reading && choices.connected, tokens: tokens) { loads.refresh() }
                .help("Read again what the agent loads now")
        }
        .padding(.top, AgentLoadsMetrics.pickersTop)
    }
}

/// Under the pickers: the read on its way, why it failed, or the agent's version and when it was read.
private struct AgentLoadsStateLine: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let agentName: String
    let isClaude: Bool
    let hostName: String

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        Group {
            if loads.reading {
                HStack(alignment: .center, spacing: AgentsMetrics.buttonSpacing) {
                    AgentLoadsSpinner(tokens: tokens)
                    (Text("Reading what \(agentName) loads…").foregroundStyle(Color(tokens.soft))
                        + Text(isClaude ? "  Claude can take up to \(Int(Limits.inventoryWait)) s." : "").foregroundStyle(mute))
                        .text(tokens, SettingsMetrics.descriptionFont)
                }
            } else if !loads.readError.isEmpty {
                Text("\(agentName) was not read: \(loads.readError)")
                    .foregroundStyle(AgentsMetrics.red(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
            } else if loads.choices?.connected == false {
                Text("\(hostName) is not connected. Bastion reads what \(agentName) loads once it is.").foregroundStyle(mute)
                    .text(tokens, SettingsMetrics.descriptionFont)
            } else if let inventory = loads.inventory {
                VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                    Text(Self.readLine(inventory, agentName: agentName)).foregroundStyle(mute).text(tokens, SettingsMetrics.descriptionFont)
                    if !inventory.error.isEmpty {
                        Text("Not all was read: \(inventory.error)").foregroundStyle(AgentsMetrics.amber(tokens))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                    }
                }
            }
        }
        .padding(.top, AgentLoadsMetrics.stateTop)
    }

    /// "Claude Code 2.1.322 · read at 14:02".
    static func readLine(_ inventory: BNAgentInventory, agentName: String) -> String {
        var parts = [inventory.agentVersion.isEmpty ? agentName : "\(agentName) \(inventory.agentVersion)"]
        if inventory.readMs > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(inventory.readMs) / 1000)
            parts.append("read at \(date.formatted(date: .omitted, time: .shortened))")
        }
        return parts.joined(separator: " · ")
    }
}

/// A small spinner drawn in the theme's colors (an arc that turns), so that a picture of the page shows it too.
struct AgentLoadsSpinner: View {
    let tokens: StyleTokens
    var size: CGFloat = 12

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !Motion.moves)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
            ZStack {
                Circle().stroke(tokens.lineShade, lineWidth: 1.5)
                Circle().trim(from: 0, to: 0.28)
                    .stroke(Color(tokens.soft), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .rotationEffect(.degrees(Motion.moves ? turn * 360 : 0))
            }
            .frame(width: size, height: size)
        }
        .accessibilityLabel("Reading")
    }
}

/// A quiet line where a list has nothing.
private struct AgentLoadsEmpty: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text).foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.descriptionFont)
            .padding(.vertical, AgentsMetrics.formRowPadding)
    }
}

/// The title of a group of rows (a source, a plugin), what it is after it, and its actions at the right.
struct AgentLoadsGroupHeader<Trailing: View>: View {
    let title: String
    var note = ""
    let tokens: StyleTokens
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.rowSpacing) {
            // A long note goes on to a second line, never cut.
            (Text(title).font(tokens.ui(AgentLoadsMetrics.groupFont, .medium)).foregroundStyle(Color(tokens.soft))
                + Text(note.isEmpty ? "" : "   \(note)").foregroundStyle(AgentsMetrics.mute(tokens)))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, AgentLoadsMetrics.groupFont)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.top, AgentLoadsMetrics.groupTop)
        .padding(.bottom, AgentLoadsMetrics.groupBottom)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A quiet text that acts, as "Open Agents" of the search's results: `soft`, `text` under the pointer; `mute` when
/// it cannot act, still read on a light page.
struct AgentLoadsLink: View {
    let title: String
    var isEnabled = true
    let tokens: StyleTokens
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(isEnabled ? Color(hovered ? tokens.text : tokens.soft) : AgentsMetrics.mute(tokens))
                .lineLimit(1)
                .fixedSize()
                .text(tokens, SettingsMetrics.noteFont)
                .contentShape(Rectangle())
        }
        .buttonStyle(AgentsAsDrawn())
        .disabled(!isEnabled)
        .onHover { hovered = $0 }
    }
}

/// What a row says while its action is on its way: the spinner and "Turning off…".
private struct AgentLoadsBusy: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: AgentsMetrics.buttonSpacing) {
            AgentLoadsSpinner(tokens: tokens)
            Text(text).foregroundStyle(Color(tokens.soft)).lineLimit(1).fixedSize().text(tokens, SettingsMetrics.descriptionFont)
        }
        .frame(height: AgentsMetrics.smallButtonHeight)
    }
}

// MARK: - MCP servers

private struct AgentLoadsServerGroup: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let keys: AgentLoadsState.Keys
    let group: AgentLoadsShown.ServerGroup
    let revision: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AgentLoadsGroupHeader(title: group.title, note: group.note, tokens: tokens) {
                HStack(spacing: SettingsMetrics.rowSpacing - AgentsMetrics.buttonSpacing) {
                    if let title = group.turnOffBrokenTitle {
                        AgentLoadsLink(title: title, isEnabled: group.broken.contains { loads.busy["server:\($0)"] == nil }, tokens: tokens) {
                            loads.switchServers(group.broken.map { .serverOff($0) }, shown: keys, revision: revision)
                        }
                    }
                    if group.kind == .claudeAI {
                        AgentLoadsLink(title: "Manage on claude.ai", tokens: tokens) { loads.openConnectorsPage() }
                    }
                }
            }
            ForEach(group.servers) { server in
                AgentLoadsServerRow(tokens: tokens, loads: loads, keys: keys, server: server, revision: revision)
                    .id(keys.row(server.id))
            }
        }
    }
}

/// One server of the agent: its dot, name, transport and host; its status, tools, plugins; its actions.
private struct AgentLoadsServerRow: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let keys: AgentLoadsState.Keys
    let server: AgentLoadsShown.Server
    let revision: UUID

    private var dot: Color {
        switch server.dot {
        case .ok: Color(nsColor: StatusBarLook.toneColor(.ok))
        case .warn: Color(AgentsMetrics.amber)
        case .del: Color(AgentsMetrics.red)
        case .faint: Color(tokens.faint)
        }
    }

    private var statusColor: Color {
        switch server.state {
        case .needsSignIn: AgentsMetrics.amber(tokens)
        case .failed: AgentsMetrics.red(tokens)
        case .connected: Color(tokens.soft)
        default: AgentsMetrics.mute(tokens)
        }
    }

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        let row = "server:\(server.id)"
        let signIn = loads.signIn.flatMap { $0.server == server.id && $0.keys == keys ? $0 : nil }
        let busy = loads.busy[row]
        let visit = loads.copyVisit
        let checked = server.canGive && loads.needsCheckedCopy(server.id, shown: keys)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: SettingsMetrics.rowSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: AgentsMetrics.dotSpacing) {
                        Circle().fill(dot).frame(width: AgentsMetrics.dot, height: AgentsMetrics.dot)
                        Text(server.name)
                            .foregroundStyle(server.isOff ? mute : Color(tokens.text))
                            .lineLimit(1)
                            .fixedSize()
                            .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                        detailText
                            .foregroundStyle(mute)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    server.notes.reduce(Text(server.statusText).foregroundStyle(statusColor)) { line, note in
                        line + Text(" · ").foregroundStyle(mute) + Text(note).foregroundStyle(mute)
                    }
                    .lineLimit(1)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .help(server.plugins.count > 1 ? "From \(server.pluginNames.joined(separator: ", "))" : "")
                    .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
                    .padding(.top, SettingsMetrics.descriptionGap)
                    if let message = loads.confirmedSwitches[row] {
                        Text(message).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.descriptionFont)
                            .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
                            .padding(.top, SettingsMetrics.descriptionGap)
                    }
                    if let signIn, !signIn.paste {
                        Text("Finish signing in to \(server.name) in your browser.").foregroundStyle(mute).text(tokens, SettingsMetrics.descriptionFont)
                            .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
                            .padding(.top, SettingsMetrics.descriptionGap)
                    }
                    if let error = loads.rowErrors[row], signIn?.paste != true {
                        AgentsErrorLine(text: error, tokens: tokens)
                            .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if checked, busy == nil, signIn == nil, !server.canSignIn, !server.canReconnect, loads.copyReview == nil,
                   loads.canReviewCopy(server.id, shown: keys, visit: visit) {
                    AgentsButton(title: "Review copy…", small: true, tokens: tokens) {
                        loads.reviewCopy(server.id, shown: keys, visit: visit)
                    }
                    .accessibilityLabel("Review copying \(server.name) to the hub")
                    .accessibilityIdentifier("agentLoads.copy.review")
                    .padding(.top, AgentsMetrics.centered(AgentsMetrics.smallButtonHeight))
                } else {
                    trailing(signIn: signIn, busy: busy)
                        .padding(.top, AgentsMetrics.centered(AgentsMetrics.smallButtonHeight))
                }
                AgentsMoreMenu(label: "Actions for \(server.name)", tokens: tokens) {
                    if server.canSignIn {
                        Button("Sign in") { loads.beginSignIn(server: server.id, urlHost: server.urlHost, shown: keys) }.disabled(loads.signIn != nil)
                    }
                    if server.canReconnect {
                        Button("Reconnect") { loads.perform(.reconnect(server.id), shown: keys) }
                    }
                    if server.canGive && !checked {
                        Button("Give to every agent") {
                            guard visit == loads.copyVisit, revision == loads.switchRevision else { return }
                            loads.perform(.giveToEveryAgent(server.id), shown: keys)
                        }
                    }
                    if server.canSignIn || server.canReconnect || (server.canGive && !checked) {
                        Divider()
                    }
                    // A choice holds for every account of the agent (CONTRACTS-12.md
                    // 9.4): a chat can move to another account by itself.
                    if server.isOff {
                        Button("Turn on for every account and folder") {
                            loads.switchServers([.serverOn(server.id)], shown: keys, revision: revision)
                        }
                    } else {
                        Button("Turn off for every account and folder") {
                            loads.switchServers([.serverOff(server.id)], shown: keys, revision: revision)
                        }
                    }
                }
                .disabled(busy != nil || signIn != nil)
                .padding(.top, AgentsMetrics.centered(AgentsMetrics.more))
                .padding(.leading, AgentsMetrics.buttonSpacing - SettingsMetrics.rowSpacing)
                .padding(.trailing, -AgentsMetrics.moreTuck)
            }
            if let review = loads.copyReview, review.checked.request.name == server.id {
                AgentServerCopyConfirmation(review: review, tokens: tokens, loads: loads)
            }
            if let receipt = loads.copyReceipt, receipt.row == row {
                Text(verbatim: receipt.message)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
                    .padding(.top, SettingsMetrics.descriptionGap)
            }
            if let signIn, signIn.paste {
                AgentLoadsPaste(tokens: tokens, loads: loads, server: server.name, finishing: signIn.finishing, error: loads.rowErrors[row])
                    .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
            }
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }

    /// The transport and the host in mono, the dot between them in the face of the interface.
    private var detailText: Text {
        var line = Text("")
        for (index, part) in server.detail.components(separatedBy: " · ").enumerated() {
            let mono = Text(part).font(tokens.mono(AgentsMetrics.asideFont - 0.5))
            line = index == 0 ? mono : line + Text(" · ").font(tokens.ui(AgentsMetrics.asideFont)) + mono
        }
        return line
    }

    /// The row's one button: "Sign in" for a server that needs it, "Reconnect" for one that failed; the action on
    /// its way instead, and "Cancel" while a sign-in waits for the browser.
    @ViewBuilder
    private func trailing(signIn: AgentLoadsState.SignIn?, busy: String?) -> some View {
        if let signIn {
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                AgentLoadsBusy(text: signIn.finishing ? "Finishing…" : "Signing in…", tokens: tokens)
                if !signIn.paste, !signIn.finishing {
                    AgentsButton(title: "Cancel", small: true, tokens: tokens) { loads.cancelSignIn() }
                }
            }
        } else if let busy {
            AgentLoadsBusy(text: busy, tokens: tokens)
        } else if server.canSignIn {
            AgentsButton(title: "Sign in", small: true, isEnabled: loads.signIn == nil, tokens: tokens) {
                loads.beginSignIn(server: server.id, urlHost: server.urlHost, shown: keys)
            }
        } else if server.canReconnect {
            AgentsButton(title: "Reconnect", small: true, tokens: tokens) { loads.perform(.reconnect(server.id), shown: keys) }
        }
    }
}

/// The address of the page that did not load, pasted to finish a sign-in.
private struct AgentLoadsPaste: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let server: String
    let finishing: Bool
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Paste the address of the page that did not load")
                .foregroundStyle(Color(tokens.text))
                .text(tokens, SettingsMetrics.descriptionFont, .medium)
            Text("Sign in to \(server) in the browser. It then goes to a page that does not load: copy its whole address here.")
                .foregroundStyle(AgentsMetrics.mute(tokens))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
                .padding(.top, SettingsMetrics.descriptionGap)
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                AgentsTextField(
                    text: Binding(get: { loads.pasted }, set: { loads.typePasted($0) }), label: "The address of the page that did not load",
                    placeholder: "http://localhost/callback?code=…", mono: true, width: nil, isEnabled: !finishing, tokens: tokens)
                AgentsButton(title: "Cancel", tokens: tokens) { loads.cancelSignIn() }
                AgentsButton(title: finishing ? "Finishing…" : "Finish", kind: .main, isEnabled: !finishing && !loads.pasted.isEmpty, tokens: tokens) {
                    loads.finishPasted()
                }
            }
            .padding(.top, AgentsMetrics.rowButtonsTop)
            if let error {
                AgentsErrorLine(text: error, tokens: tokens)
            }
        }
        .padding(AgentsMetrics.formInset)
        // The text's color, not white: the box shows on a theme the owner made light too.
        .background(RoundedRectangle(cornerRadius: AgentsMetrics.formRadius).fill(Color(tokens.text, alpha: AgentsMetrics.formAlpha)))
        .padding(.top, AgentLoadsMetrics.pasteTop)
    }
}

// MARK: - Plugins

private struct AgentLoadsPlugins: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let keys: AgentLoadsState.Keys
    let plugins: [AgentLoadsShown.Plugin]
    let syncedOn: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(title: "Plugins", tokens: tokens) {
                if syncedOn.isEmpty {
                    Text(AgentLoadsShown.count(plugins.count, "plugin")).foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.noteFont)
                } else {
                    AgentLoadsLink(title: "Turn off all synced plugins", isEnabled: syncedOn.contains { loads.busy["plugin:\($0)"] == nil }, tokens: tokens) {
                        loads.perform(syncedOn.map { .pluginOff($0) }, shown: keys)
                    }
                }
            }
            if plugins.isEmpty {
                AgentLoadsEmpty(text: "No plugin is installed.", tokens: tokens)
            }
            ForEach(plugins) { plugin in
                AgentLoadsPluginRow(tokens: tokens, loads: loads, keys: keys, plugin: plugin)
                    .id(keys.row("plugin:\(plugin.id)"))
            }
        }
    }
}

/// One plugin: its name and version, where it comes from, what it holds (a click opens the names), its switch.
private struct AgentLoadsPluginRow: View {
    let tokens: StyleTokens
    @ObservedObject var loads: AgentLoadsState
    let keys: AgentLoadsState.Keys
    let plugin: AgentLoadsShown.Plugin

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        let row = "plugin:\(plugin.id)"
        let busy = loads.busy[row]
        let open = loads.openParts.contains(plugin.id)
        HStack(alignment: .top, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: AgentsMetrics.nameSpacing) {
                    Text(plugin.name)
                        .foregroundStyle(plugin.enabled ? Color(tokens.text) : mute)
                        .lineLimit(1)
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                    Text(plugin.version).foregroundStyle(mute).monospacedDigit().lineLimit(1).fixedSize().text(tokens, AgentsMetrics.asideFont)
                    if !plugin.enabled {
                        Text("Off").foregroundStyle(mute).fixedSize().text(tokens, AgentsMetrics.asideFont)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    if !plugin.note.isEmpty {
                        Text(plugin.note).foregroundStyle(mute).lineLimit(1).text(tokens, SettingsMetrics.descriptionFont)
                    }
                    if !plugin.note.isEmpty, !plugin.countsText.isEmpty {
                        Text(" · ").foregroundStyle(mute).text(tokens, SettingsMetrics.descriptionFont)
                    }
                    if !plugin.countsText.isEmpty {
                        AgentLoadsDisclosure(title: plugin.countsText, open: open, tokens: tokens) { loads.toggleParts(plugin.id) }
                            .accessibilityLabel("\(plugin.countsText) of \(plugin.name)")
                    }
                }
                .padding(.top, SettingsMetrics.descriptionGap)
                if open {
                    AgentLoadsPluginParts(tokens: tokens, plugin: plugin)
                }
                if let error = loads.rowErrors[row] {
                    AgentsErrorLine(text: error, tokens: tokens)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let busy {
                    AgentLoadsBusy(text: busy, tokens: tokens)
                } else {
                    SettingsSwitch(on: plugin.enabled, label: "\(plugin.name) on") { on in
                        loads.perform(on ? .pluginOn(plugin.id) : .pluginOff(plugin.id), shown: keys)
                    }
                }
            }
            .padding(.top, AgentsMetrics.centered(SettingsMetrics.switchHeight))
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// The names in a plugin: its skills, its hooks, its MCP servers.
private struct AgentLoadsPluginParts: View {
    let tokens: StyleTokens
    let plugin: AgentLoadsShown.Plugin

    var body: some View {
        let parts = [("Skills", plugin.skills), ("Hooks", plugin.hooks), ("MCP servers", plugin.servers)].filter { !$0.1.isEmpty }
        VStack(alignment: .leading, spacing: AgentLoadsMetrics.partsSpacing) {
            ForEach(parts, id: \.0) { title, names in
                HStack(alignment: .top, spacing: AgentsMetrics.nameSpacing) {
                    Text(title).foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, SettingsMetrics.descriptionFont)
                        .frame(width: AgentLoadsMetrics.partLabel, alignment: .leading)
                    // The names' first line on the label's.
                    AgentLoadsNames(names: names, tokens: tokens)
                        .padding(.top, (SettingsMetrics.descriptionFont - AgentLoadsMetrics.folderFont) * SettingsMetrics.bodyLeading / 2)
                }
            }
        }
        .padding(.top, AgentLoadsMetrics.partsTop)
    }
}

// MARK: - Skills and hooks

/// The skills of one source, as one row: the source at the left, their names at the right and the folder that holds
/// them under the names. Skills in several folders: each with its own, at the right of its name.
private struct AgentLoadsSkillGroup: View {
    let tokens: StyleTokens
    let group: AgentLoadsShown.ItemGroup

    var body: some View {
        if group.folder.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                AgentLoadsGroupHeader(title: group.title, note: group.note, tokens: tokens) { EmptyView() }
                ForEach(group.items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.rowSpacing) {
                        Text(item.name).font(tokens.mono(AgentLoadsMetrics.folderFont + 0.5)).foregroundStyle(Color(tokens.text)).lineLimit(1).fixedSize()
                        Spacer(minLength: 0)
                        AgentLoadsFolder(folder: item.folder, size: AgentLoadsMetrics.folderFont, tokens: tokens)
                    }
                    .padding(.vertical, AgentLoadsMetrics.itemPadding)
                }
            }
        } else {
            AgentLoadsSourceRow(tokens: tokens, title: group.title, note: group.note, names: group.items.map(\.name), folder: group.folder)
        }
    }
}

/// One source of skills or hooks: its name and what it is at the left (`w-[240px]`), the names it holds at the right,
/// and under them the folder that holds them.
private struct AgentLoadsSourceRow: View {
    let tokens: StyleTokens
    let title: String
    let note: String
    let names: [String]
    var folder = ""

    var body: some View {
        HStack(alignment: .top, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).foregroundStyle(Color(tokens.text)).lineLimit(1).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                if !note.isEmpty {
                    // "Synced from your claude.ai organization" goes on to a second line, never cut.
                    Text(note).foregroundStyle(AgentsMetrics.mute(tokens)).fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .padding(.top, SettingsMetrics.descriptionGap)
                }
            }
            .frame(width: AgentLoadsMetrics.sourceLabel, alignment: .leading)
            VStack(alignment: .leading, spacing: AgentLoadsMetrics.folderTop) {
                AgentLoadsNames(names: names, tokens: tokens)
                if !folder.isEmpty {
                    AgentLoadsFolder(folder: folder, size: AgentLoadsMetrics.folderFont - 0.5, tokens: tokens)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, (SettingsMetrics.labelLeading - AgentLoadsMetrics.folderFont * SettingsMetrics.bodyLeading) / 2 + 2)
        }
        .padding(.vertical, AgentsMetrics.formRowPadding)
    }
}

/// Names in mono, each whole on its line (a name breaks at none of its hyphens), a quiet dot after all but the last.
private struct AgentLoadsNames: View {
    let names: [String]
    let tokens: StyleTokens

    var body: some View {
        AgentLoadsFlow(spacing: AgentLoadsMetrics.namesGap, lineSpacing: AgentLoadsMetrics.namesSpacing) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 0) {
                    Text(name).font(tokens.mono(AgentLoadsMetrics.folderFont)).foregroundStyle(Color(tokens.soft))
                    if index < names.count - 1 {
                        Text("  ·").font(tokens.ui(AgentLoadsMetrics.folderFont)).foregroundStyle(AgentsMetrics.mute(tokens))
                    }
                }
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A folder in mono, in the longest of its forms that fits (`folderForms`); the whole folder under the pointer.
private struct AgentLoadsFolder: View {
    let folder: String
    let size: CGFloat
    let tokens: StyleTokens

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(AgentLoadsShown.ItemGroup.folderForms(folder), id: \.self) { form in
                Text(form).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(tokens.mono(size))
        .foregroundStyle(AgentsMetrics.mute(tokens))
        .help(folder)
    }
}

/// Its views side by side, on as many lines as the width needs, each line from the left.
struct AgentLoadsFlow: Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat

    /// The place of each view, from the top left, for lines `width` wide; and the size of the whole.
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            places.append(CGPoint(x: x, y: y))
            widest = max(widest, x + size.width)
            x += size.width + spacing
            line = max(line, size.height)
        }
        return (places, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let arranged = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? arranged.size.width, height: arranged.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = arrange(bounds.width, subviews).places
        for (subview, place) in zip(subviews, places) {
            subview.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: .unspecified)
        }
    }
}

/// A quiet text with a chevron that opens what it counts.
private struct AgentLoadsDisclosure: View {
    let title: String
    let open: Bool
    let tokens: StyleTokens
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title).lineLimit(1).fixedSize().text(tokens, SettingsMetrics.descriptionFont)
                Image(systemName: "chevron.right")
                    .font(.system(size: AgentLoadsMetrics.chevron, weight: .semibold))
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .foregroundStyle(Color(hovered ? tokens.text : tokens.soft))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(open ? "Hide the names" : "Show the names")
    }
}

/// The hooks of one source, as one row: the source at the left, its events at the right.
private struct AgentLoadsHookRow: View {
    let tokens: StyleTokens
    let group: AgentLoadsShown.ItemGroup

    var body: some View {
        AgentLoadsSourceRow(tokens: tokens, title: group.title, note: group.note, names: group.items.map(\.name))
    }
}
