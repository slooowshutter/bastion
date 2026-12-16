import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

struct PhoneToolsInventory: View {
    let machine: PhoneMachineRow
    let model: PhoneModel
    let selected: @MainActor () -> Bool
    @Environment(\.scenePhase) private var phase
    @State private var reader = PhoneToolsInventoryRead()
    @State private var visible = false
    @State private var confirming = false

    private var active: Bool { visible && phase == .active && selected() }

    private var readLabel: String {
        if reader.busy { return reader.servers == nil ? "Reading…" : "Updating…" }
        return reader.servers == nil ? "Read" : "Refresh"
    }

    var body: some View {
        let options = active ? PhoneToolsInventoryRead.options(machine, model: model) : []
        let visit = reader.visit
        let revision = reader.revision
        VStack(alignment: .leading, spacing: H.gap) {
            Text("Agent servers").phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            if options.isEmpty {
                Text("No verified agent accounts available for this Mac.")
            } else if options == reader.choices {
                Text("These MCP servers come from the Mac’s home folder. Workspace settings are excluded.")
                if options.count > 1 {
                    Menu {
                        ForEach(options) { item in
                            Button {
                                guard active, options == PhoneToolsInventoryRead.options(machine, model: model) else { return }
                                reader.select(item, visit: visit)
                            } label: { Text(verbatim: item.label) }
                        }
                    } label: {
                        HStack {
                            Text(verbatim: reader.choice?.label ?? "Choose organization, agent and account")
                            Image(systemName: "chevron.up.chevron.down")
                        }
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .foregroundStyle(C.accent)
                    }
                    .accessibilityIdentifier("tools.inventory.choose")
                } else if let choice = reader.choice {
                    Text(verbatim: choice.label).foregroundStyle(C.text)
                }
                if let choice = reader.choice {
                    if choice.keys.agent == AgentKinds.claude.builtInID {
                        Text("Checking starts Claude Code on the Mac. No message is sent.")
                            .accessibilityIdentifier("tools.inventory.claude")
                    }
                    Button(readLabel) {
                        reader.read(choice, visit: visit, on: machine, model: model, selected: { active })
                    }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .foregroundStyle(C.accent)
                    .disabled(reader.busy || reader.review != nil)
                    .accessibilityIdentifier("tools.inventory.read")
                    if let problem = reader.problem { Text(verbatim: problem) }
                    if let text = reader.confirmation {
                        Text(verbatim: text)
                            .foregroundStyle(C.text)
                            .accessibilityIdentifier("tools.inventory.confirmed")
                            .onAppear {
                                guard active, revision == reader.revision, reader.confirmation == text,
                                      options == PhoneToolsInventoryRead.options(machine, model: model) else { return }
                                AccessibilityNotification.Announcement(text).post()
                            }
                    }
                    if let servers = reader.servers {
                        PhoneToolsInventoryRows(servers: servers, agent: choice.keys.agent) { server in
                            if reader.prepare(server, choice: choice, visit: visit, revision: revision,
                                              on: machine, model: model, selected: active) {
                                confirming = true
                            }
                        }
                        .disabled(reader.busy || reader.review != nil)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, H.gap)
        .alert(Text(verbatim: reader.review?.question ?? ""), isPresented: $confirming, presenting: reader.review) { target in
            Button(target.action) {
                reader.confirm(target, on: machine, model: model, selected: { active })
            }
            Button("Cancel", role: .cancel) { reader.cancel(target) }
        } message: { target in
            Text(verbatim: target.detail)
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            confirming = false
            reader.reset([])
        }
        .onChange(of: options, initial: true) { _, latest in
            confirming = false
            reader.reset(latest)
        }
    }
}

struct PhoneToolsInventoryRows: View {
    let servers: [BNAgentServer]
    let agent: String
    var change: (@MainActor (BNAgentServer) -> Void)? = nil

    private enum Purpose { case signIn, sharing, other }

    var body: some View {
        let groups = Dictionary(grouping: servers) { server -> Purpose in
            if server.status == "needs_auth" { return .signIn }
            if server.copyable && !server.inBastion && (server.status == "connected" || server.status == "configured") {
                return .sharing
            }
            return .other
        }
        if servers.isEmpty { Text("No agent servers reported.") }
        if let login = groups[.signIn] {
            heading("Sign in on Mac")
            if agent == AgentKinds.claude.builtInID {
                Text(verbatim: "Open Settings → Agents → What each agent loads. Choose Sign in for this account or Manage on claude.ai for connectors.")
                    .accessibilityIdentifier("tools.inventory.login")
            } else {
                Text("Sign in through the agent on your Mac.")
                    .accessibilityIdentifier("tools.inventory.login")
            }
            ForEach(login, id: \.name) { row($0) }
        }
        if let sharing = groups[.sharing] {
            heading("Review sharing on Mac")
            Text("In Settings → Agents → What each agent loads, look for Give to every agent in the server menu.")
                .accessibilityIdentifier("tools.inventory.sharing")
            ForEach(sharing, id: \.name) { row($0) }
        }
        if let other = groups[.other] {
            if groups.count > 1 { heading("Other agent servers") }
            ForEach(other, id: \.name) { row($0) }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(verbatim: title).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
            .padding(.top, H.gap)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ server: BNAgentServer) -> some View {
        let state = switch server.status {
        case "connected": "Connected · \(server.toolCount) \(server.toolCount == 1 ? "tool" : "tools")"
        case "configured": "Configured"
        case "pending": "Pending"
        case "needs_auth": server.transport == "claudeai-proxy" ? "Needs sign-in on claude.ai" : "Needs sign-in"
        case "failed": "Failed"
        case "off": "Off"
        case "disabled": "Disabled"
        default: "Unknown"
        }
        return VStack(alignment: .leading, spacing: H.gap) {
            VStack(alignment: .leading, spacing: H.gap) {
                Text(verbatim: server.name).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                Text(verbatim: state)
                if !server.urlHost.isEmpty { Text(verbatim: server.urlHost) }
                if server.inBastion { Text("Also in the hub by name or address") }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tools.inventory.server." + server.name)
            if let change, server.status != "unknown" {
                let who = AgentKinds.name(ofAgent: agent, in: [])
                Toggle(isOn: Binding(get: { !server.off }, set: { on in
                    if on == server.off { change(server) }
                })) {
                    Text(verbatim: "Use with \(who)").foregroundStyle(C.text)
                }
                .toggleStyle(.switch)
                .tint(C.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityLabel(Text(verbatim: "Use \(server.name) with \(who)"))
                .accessibilityHint("Review the change for all accounts and folders on this Mac.")
                .accessibilityIdentifier("tools.inventory.switch." + server.name)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PhoneTheme.Metric.cardInside)
        .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius).fill(C.surface))
    }
}
