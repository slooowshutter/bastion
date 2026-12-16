import BastionKit
import SwiftUI

/// Ports are replacements on the existing host stream. Retain only fields that can be shown.
struct PhoneRunningServers: Equatable, Sendable {
    struct Listener: Equatable, Identifiable, Sendable {
        let id: UInt32
        let command: String
        let tree: String?

        init(_ value: BNListeningPort, tree: String?) {
            id = value.port
            self.tree = tree
            let raw = value.command
            // A process controls its own name. Never display arguments, paths or links.
            let simple = !raw.isEmpty && raw.unicodeScalars.count <= Limits.portCommandMaxChars
                && raw.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_+".contains($0)) }
            command = simple && !ToolCallText.sensitive(raw) ? raw : "Server"
        }
    }

    struct Workspace: Equatable, Identifiable, Sendable {
        let id: String
        let projectID: String
        let project: String
        let name: String
        let listeners: [Listener]
        private let created: UInt64
        private let projectCreated: UInt64
        private let portBase: UInt32

        init?(_ id: String, work: WorkState, listeners: [Listener]) {
            guard BastionID.isValid(id), !work.isChiefWorkspace(id),
                  work.workspaces.count(where: { $0.workspaceID == id }) == 1,
                  let space = work.workspaces.first(where: { $0.workspaceID == id }),
                  space.state == .ready, space.createdMs > 0, space.archivedMs == 0,
                  space.movedMs == 0, space.movedToHostID.isEmpty, space.moveID.isEmpty,
                  space.chiefThreadID.isEmpty, BastionID.isValid(space.projectID),
                  work.projects.count(where: { $0.projectID == space.projectID }) == 1,
                  let owner = work.projects.first(where: { $0.projectID == space.projectID }),
                  owner.createdMs > 0, !owner.chief, owner.kind == .git || owner.kind == .folder,
                  Self.safe(space.name), Self.safe(owner.name) else { return nil }
            self.id = id
            self.listeners = listeners
            projectID = owner.projectID
            project = owner.name
            name = space.name
            created = space.createdMs
            projectCreated = owner.createdMs
            portBase = space.portBase
        }

        private static func safe(_ title: String) -> Bool {
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !title.contains("://")
                && !title.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isBidiControl }
                && !ToolCallText.sensitive(title)
        }

        func current(in work: WorkState) -> Workspace? {
            guard let next = Workspace(id, work: work, listeners: listeners),
                  next.projectID == projectID, next.projectCreated == projectCreated,
                  next.created == created, next.portBase == portBase else { return nil }
            return next
        }
    }

    let machine: PhoneMachineLink.ID
    private(set) var workspaces: [String: Workspace] = [:]

    mutating func receive(_ message: BNHostMessage, work: WorkState) {
        let reports: [BNWorkspacePorts]
        switch message.body {
        case .resumeReset(let reset):
            guard case .host(let initial) = reset.state else { return }
            workspaces = [:]
            reports = initial.snapshot.ports
        case .hostEvent(let event):
            switch event.event {
            case .workspacePorts(let report): reports = [report]
            case .workspaceRemoved(let removed):
                workspaces[removed.id] = nil
                return
            case .workspaceUpserted, .projectUpserted, .projectRemoved:
                workspaces = workspaces.compactMapValues { $0.current(in: work) }
                return
            default: return
            }
        default: return
        }
        // One event contains the full list for this workspace. Check the original list
        // before displaying anything that the shared store had to sort or deduplicate.
        var ports = PortsState()
        PortsStore.reduce(&ports, message)
        var seen = Set<String>()
        for report in reports {
            let id = report.workspaceID
            workspaces[id] = nil
            guard seen.insert(id).inserted, let list = ports.byWorkspace[id],
                  list.count <= Limits.portsMax, list == report.ports else { continue }
            let rows = list.map { Listener($0, tree: ports.treeLabel(workspaceID: id, listener: $0)) }
            workspaces[id] = Workspace(id, work: work, listeners: rows)
        }
    }

    func rows(on live: PhoneMachineLink) -> [Workspace] {
        guard live.id == machine, machine.epoch != nil else { return [] }
        return workspaces.values.compactMap { $0.current(in: live.host.work) }.sorted {
            ($0.project, $0.projectID, $0.name, $0.id) < ($1.project, $1.projectID, $1.name, $1.id)
        }
    }
}

extension PhoneHost {
    mutating func receiveServers(_ message: BNHostMessage, previousSequence: UInt64, effect: HostEffect,
                                 connection: Connection, generation: Int) {
        guard effect != .subscribeAgain else {
            runningServers = nil
            return
        }
        switch message.body {
        case .resumeReset(let reset):
            guard case .host = reset.state else { return }
            runningServers = nil
            guard let live = PhoneMachineLink(id, hosts: [self], connection: connection, generation: generation),
                  live.id.epoch != nil else { return }
            runningServers = PhoneRunningServers(machine: live.id)
        case .hostEvent where host.seq != previousSequence: break
        default: return
        }
        runningServers?.receive(message, work: work)
    }
}

struct PhoneRunningPanel: View {
    private typealias C = PhoneTheme.Color
    private typealias M = PhoneTheme.Metric
    let mac: PhoneMachineRow
    let model: PhoneModel
    @Environment(\.scenePhase) private var phase
    @State private var expanded: PhoneMachineLink.ID?

    private var current: PhoneMachineLink? {
        let id = mac.recordID
        guard phase == .active, let connection = model.connection(ofRecord: id),
              let live = PhoneMachineLink(id, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[id, default: 0]),
              live.matches(mac) else { return nil }
        return live
    }

    var body: some View {
        if let live = current, let report = live.host.runningServers {
            let rows = report.rows(on: live)
            if !rows.isEmpty {
                let count = rows.reduce(0) { $0 + $1.listeners.count }
                let open = expanded == live.id
                VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                    Button {
                        guard current?.id == live.id else { return }
                        expanded = open ? nil : live.id
                    } label: {
                        HStack {
                            Label("Running", systemImage: "server.rack")
                            Spacer(minLength: 0)
                            Text(verbatim: String(count)).monospacedDigit()
                            Image(systemName: open ? "chevron.up" : "chevron.down")
                        }
                        .frame(minHeight: M.tap)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .foregroundStyle(C.accent)
                    .accessibilityLabel(Text(verbatim: "Running on \(mac.machine.name), \(count) listening \(count == 1 ? "port" : "ports")"))
                    .accessibilityValue(open ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("machines.running.\(mac.recordID)")
                    if open {
                        ForEach(rows) { workspace in Self.card(workspace) }
                    }
                }
                .padding(.horizontal, M.side)
                .padding(.bottom, M.side)
                .onDisappear { expanded = nil }
            }
        }
    }

    static func card(_ workspace: PhoneRunningServers.Workspace, on mac: String? = nil) -> some View {
        let key = mac.map { $0 + "." + workspace.id } ?? workspace.id
        return VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Text(verbatim: workspace.project + " / " + workspace.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("running.workspace.\(key)")
            ForEach(workspace.listeners) { listener in
                VStack(alignment: .leading) {
                    Text(verbatim: "\(listener.command) · Port \(listener.id)")
                        .font(.system(.footnote, design: .monospaced)).foregroundStyle(C.body)
                    if let tree = listener.tree {
                        Text(verbatim: tree).font(.footnote).foregroundStyle(C.soft)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("running.port.\(key).\(listener.id)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(M.cardInside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(C.bg, in: RoundedRectangle(cornerRadius: PhoneTheme.ChatsSheet.actionRadius))
    }
}
