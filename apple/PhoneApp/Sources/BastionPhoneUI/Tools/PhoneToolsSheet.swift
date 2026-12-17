import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneToolsSheet: View {
    let machines: [PhoneMachineRow]
    let source: @MainActor (String) -> PhoneToolsSnapshot?
    var retry: PhoneHubRetry?
    var model: PhoneModel?
    @State var selectedID: String?
    var pinnedProject: PhoneProject?
    @State private var inventoryVisit: UUID? = UUID()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let machine = machines.first { $0.id == selectedID }
        VStack(spacing: 0) {
            HStack(spacing: H.gap) {
                heading("Tools")
                Spacer(minLength: 0)
                Button("Done") {
                    inventoryVisit = nil
                    dismiss()
                }
                    .phoneFont(H.rowSize, .semibold)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("tools.done")
            }
            .padding(.top, M.side)
            ScrollView {
                VStack(alignment: .leading, spacing: H.gap) {
                    if let project = pinnedProject {
                        if machines.count == 1, let machine, machine.link == .connected,
                           machine.id == project.recordID, machine.machine == project.machine,
                           let status = source(machine.id) {
                            Text(verbatim: "\(project.name) · \(machine.machine.name)")
                                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                                .accessibilityIdentifier("project.tools.scope")
                            Text("These servers are on this Mac. Organizations using the same server share its login. A workspace can override organization access.")
                                .fixedSize(horizontal: false, vertical: true)
                            switch status {
                            case .waiting:
                                Text("This Mac hasn’t reported its tools yet.")
                            case .connected(let accounts, let servers):
                                PhoneToolsContent(accounts: accounts, servers: servers).serverCards(showOrigins: false)
                            }
                        } else {
                            Text("This project or Mac is no longer available.")
                        }
                    } else if machines.isEmpty {
                        Text("Pair a Mac to see its tools.")
                    } else {
                        if let model { PhoneToolsComparison(model: model, machines: machines) }
                        PhoneUsageSheet.machineMenu(machine, in: machines) { id in
                            if selectedID != id { inventoryVisit = UUID() }
                            selectedID = id
                        }
                            .accessibilityIdentifier("tools.machine")
                        if let machine {
                            switch machine.link == .connected ? source(machine.id) : nil {
                            case .waiting?: Text("Catching up…")
                            case .connected(let accounts, let servers)?:
                                PhoneToolsContent(accounts: accounts, servers: servers, machine: machine, retry: retry,
                                                  selected: { selectedID == machine.id })
                                if let model, let visit = inventoryVisit, machines.count(where: { $0.id == machine.id }) == 1 {
                                    PhoneToolsInventory(machine: machine, model: model, selected: {
                                        selectedID == machine.id && inventoryVisit == visit
                                    })
                                    .id(visit)
                                }
                            case nil: Text("Reconnect to this Mac to see its tools.")
                            }
                        } else {
                            Text("Choose a Mac to see its tools.")
                        }
                    }
                }
                .phoneFont(H.rowSize)
                .foregroundStyle(C.soft)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, H.sectionTop)
            }
        }
        .padding(.horizontal, M.side)
        .background(C.bg.ignoresSafeArea())
        .buttonStyle(PhonePlainStyle())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.tools")
    }
}

@MainActor private func heading(_ title: String) -> some View {
    Text(verbatim: title).phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
        .accessibilityAddTraits(.isHeader)
}

struct PhoneToolsContent: View {
    let accounts: GitLoginAssignments
    let servers: [PhoneToolServer]
    var machine: PhoneMachineRow?
    var retry: PhoneHubRetry?
    var selected: @MainActor () -> Bool = { false }

    var body: some View {
        heading("GitHub logins")
        if accounts.rows.isEmpty { Text("No GitHub logins listed.") }
        ForEach(accounts.rows) { row in
            card(name: row.name) {
                Text(verbatim: row.status)
                Text(verbatim: row.assignment)
            }
        }
        if !accounts.unassigned.isEmpty {
            Text("No login selected for \(accounts.unassigned.formatted(.list(type: .and))).")
        }
        if !accounts.unresolved.isEmpty {
            Text("Couldn’t identify the login for \(accounts.unresolved.formatted(.list(type: .and))).")
        }
        serverCards(showOrigins: true)
    }

    @ViewBuilder fileprivate func serverCards(showOrigins: Bool) -> some View {
        heading("MCP servers").padding(.top, H.gap)
        if showOrigins {
            Text("Only names, origins and status are shown. Manage access on your Mac.")
        } else {
            Text("Check a chat’s tools for its actual access.")
        }
        if servers.isEmpty { Text("No servers listed.") }
        if showOrigins, servers.contains(where: { $0.state == .needsLogin }) {
            Text("In Dashboard → Tools → MCP servers on Mac, select this machine and choose Log in.")
                .accessibilityIdentifier("tools.hub.login")
        }
        ForEach(showOrigins ? loginFirst : servers) { server in
            card(name: server.name, hub: true) {
                if showOrigins { Text(verbatim: server.origin) }
                HStack {
                    Image(systemName: "circle.fill")
                        .phoneFont(PhoneTheme.Drawer.machineDot)
                        .foregroundStyle(tone(server.state))
                        .accessibilityHidden(true)
                    if let count = server.count {
                        Text(verbatim: "\(server.status) · \(count) \(count == 1 ? "tool" : "tools")")
                    } else {
                        Text(verbatim: server.status)
                    }
                }
                if let problem = server.problem { Text(verbatim: problem) }
                if !showOrigins, server.state == .needsLogin {
                    Text("On your Mac, open Dashboard → Tools → MCP servers and choose Log in.")
                }
                if let machine, let retry, let target = retry.target(machine, server) {
                    if retry.sending == target || retry.waiting == target {
                        ProgressView("Connecting…").tint(C.accent)
                            .accessibilityIdentifier("tools.connecting")
                    } else {
                        if retry.refused == target { Text("Couldn’t reconnect. Check this server on your Mac.") }
                        Button("Try again") {
                            if selected() { retry.retry(target, on: machine) }
                        }
                        .frame(minHeight: M.tap)
                        .foregroundStyle(C.accent)
                        .accessibilityLabel("Try connecting to \(server.name) again")
                        .accessibilityIdentifier("tools.retry." + server.id)
                        .disabled(retry.sending != nil)
                    }
                } else if server.state == .connecting {
                    ProgressView().tint(C.accent).accessibilityHidden(true)
                }
            }
        }
    }

    var loginFirst: [PhoneToolServer] {
        servers.filter { $0.state == .needsLogin } + servers.filter { $0.state != .needsLogin }
    }

    private func tone(_ state: BNMcpServerState) -> Color {
        switch state {
        case .ready: C.add
        case .failed: C.del
        case .needsLogin, .connecting: C.amber
        default: C.soft
        }
    }

    private func card(name: String, hub: Bool = false, @ViewBuilder detail: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            HStack {
                Text(verbatim: name).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                if hub {
                    Text("Hub").phoneFont(H.rowSize, .medium)
                        .padding(.horizontal, H.gap)
                        .background(C.codeWash, in: Capsule())
                }
            }
            detail()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(M.cardInside)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
        .accessibilityElement(children: hub ? .contain : .combine)
    }
}
