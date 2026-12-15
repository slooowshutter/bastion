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

    private var active: Bool { visible && phase == .active && selected() }

    var body: some View {
        let options = active ? PhoneToolsInventoryRead.options(machine, model: model) : []
        let visit = reader.visit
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
                    Button(reader.busy ? "Reading…" : reader.servers == nil ? "Read" : "Refresh") {
                        reader.read(choice, visit: visit, on: machine, model: model, selected: { active })
                    }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .foregroundStyle(C.accent)
                    .disabled(reader.busy)
                    .accessibilityIdentifier("tools.inventory.read")
                    if let problem = reader.problem { Text(verbatim: problem) }
                    if let servers = reader.servers {
                        if servers.isEmpty { Text("No agent servers reported.") }
                        ForEach(servers, id: \.name) { server in
                            row(server, agent: choice.keys.agent)
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, H.gap)
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            reader.reset([])
        }
        .onChange(of: options, initial: true) { _, latest in reader.reset(latest) }
    }

    private func row(_ server: BNAgentServer, agent: String) -> some View {
        let state = switch server.status {
        case "connected": "Connected · \(server.toolCount) \(server.toolCount == 1 ? "tool" : "tools")"
        case "configured": "Configured"
        case "pending": "Pending"
        case "needs_auth": "Needs sign-in"
        case "failed": "Failed"
        case "off": "Off"
        case "disabled": "Disabled"
        default: "Unknown"
        }
        return VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: server.name).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
            Text(verbatim: state)
            if !server.urlHost.isEmpty { Text(verbatim: server.urlHost) }
            if server.inBastion { Text("Also in the hub") }
            if server.status == "needs_auth" {
                if agent == AgentKinds.claude.builtInID {
                    Text("On your Mac, open Settings → Agents → What each agent loads and choose Sign in.")
                } else {
                    Text("Sign in through the agent on your Mac.")
                }
            } else if server.copyable && !server.inBastion && (server.status == "connected" || server.status == "configured") {
                Text("To check sharing options on your Mac, look for Give to every agent in Settings → Agents → What each agent loads.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PhoneTheme.Metric.cardInside)
        .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius).fill(C.surface))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tools.inventory.server." + server.name)
    }
}
