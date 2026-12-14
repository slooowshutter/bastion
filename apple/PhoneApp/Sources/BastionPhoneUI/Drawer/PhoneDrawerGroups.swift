import BastionKit
import Foundation
import Observation
import os

/// One menu per paired record. A group ID is meaningful only on that record.
struct PhoneDrawerGroups: Equatable, Sendable {
    let recordID: String
    let hostID: String?
    let epoch: UInt32?
    let machine: String
    let groups: [BNWorkspaceGroup]
    let duplicateGroups: Set<String>
    let current: Bool
    let connectionID: ObjectIdentifier?

    init(_ host: PhoneHost, machine: String, connection: Connection?) {
        recordID = host.id
        hostID = host.record.firstHostID
        epoch = host.host.epoch
        self.machine = machine
        var known = Set<String>()
        var repeated = Set<String>()
        groups = host.work.workspaceGroups.filter { group in
            guard !group.groupID.isEmpty else { return false }
            if known.insert(group.groupID).inserted { return true }
            repeated.insert(group.groupID)
            return false
        }
        duplicateGroups = repeated
        current = PhoneMachineRow.link(of: host) == .connected && !host.catchingUp
        connectionID = current ? connection.map(ObjectIdentifier.init) : nil
    }

    @MainActor static func live(_ model: PhoneModel) -> [Self] {
        let names = PhoneArchiveActions.live(model)
        return model.hosts.map { host in
            Self(host, machine: names.machine(host.id, named: host.record.name), connection: model.connection(ofRecord: host.id))
        }
    }

    func selection(_ row: PhoneDrawerRow) -> String {
        guard row.recordID.utf8.elementsEqual(recordID.utf8),
              groups.contains(where: { $0.groupID.utf8.elementsEqual(row.groupID.utf8) }) else { return "" }
        return row.groupID
    }

    func isLive(on host: PhoneHost, connection: Connection) -> Bool {
        host.id.utf8.elementsEqual(recordID.utf8) && host.record.firstHostID == hostID && host.host.epoch == epoch
            && connectionID == ObjectIdentifier(connection) && PhoneMachineRow.link(of: host) == .connected && !host.catchingUp
    }
}

struct PhoneDrawerGroupSection: Identifiable {
    enum ID: Hashable {
        case group(recordID: String, groupID: String)
        case done(recordID: String)
    }
    let id: ID
    let title: String
    let rows: [PhoneDrawerRow]
}

extension PhoneDrawerValues {
    var hasGroups: Bool { groupHosts.contains { !$0.groups.isEmpty } }

    func grouped(_ shown: [PhoneDrawerRow]) -> [PhoneDrawerGroupSection] {
        let byHost = Dictionary(grouping: shown.filter { !pinned.contains($0.id) }, by: \.recordID)
        var active: [PhoneDrawerGroupSection] = []
        var done: [PhoneDrawerGroupSection] = []
        for host in groupHosts {
            guard let rows = byHost[host.recordID] else { continue }
            let known = Set(host.groups.map { Data($0.groupID.utf8) })
            let members = Dictionary(grouping: rows.filter { $0.group != .done }) {
                $0.recordID.utf8.elementsEqual(host.recordID.utf8) && known.contains(Data($0.groupID.utf8)) ? $0.groupID : ""
            }
            func title(_ name: String, count: Int) -> String {
                "\(name) · \(count)" + (groupHosts.count > 1 ? " · \(host.machine)" : "")
            }
            func append(_ id: String, _ name: String) {
                guard let matches = members[id] else { return }
                active.append(PhoneDrawerGroupSection(
                    id: .group(recordID: host.recordID, groupID: id), title: title(name, count: matches.count), rows: matches))
            }
            for group in host.groups { append(group.groupID, group.name) }
            append("", "No group")
            let finished = rows.filter { $0.group == .done }
            if !finished.isEmpty {
                done.append(PhoneDrawerGroupSection(
                    id: .done(recordID: host.recordID), title: title("Done", count: finished.count), rows: finished))
            }
        }
        return active + done
    }
}

struct PhoneDrawerGroupMove: Sendable {
    let source: PhoneDrawerGroups
    let workspaceID: String
    let projectID: String
    let createdMs: UInt64
    let previous: String
    let destination: String

    init?(_ row: PhoneDrawerRow, on source: PhoneDrawerGroups, to groupID: String) {
        guard row.recordID.utf8.elementsEqual(source.recordID.utf8), !row.workspace.id.isEmpty,
              let created = UInt64(exactly: row.workspace.created), !source.duplicateGroups.contains(groupID),
              groupID.isEmpty || source.groups.contains(where: { $0.groupID.utf8.elementsEqual(groupID.utf8) }),
              source.selection(row) != groupID else { return nil }
        self.source = source
        workspaceID = row.workspace.id
        projectID = row.projectID
        createdMs = created
        previous = row.groupID
        destination = groupID
    }

    @MainActor func perform(on model: PhoneModel) async throws {
        guard model.hosts.count(where: { $0.id == source.recordID }) == 1,
              let host = model.hosts.first(where: { $0.id == source.recordID }),
              let connection = model.connection(ofRecord: source.recordID),
              source.isLive(on: host, connection: connection) else {
            throw PhoneCreateError(message: "Wait for \(source.machine) to reconnect and finish syncing, then try again.")
        }
        let currentGroups = PhoneDrawerGroups(host, machine: source.machine, connection: connection)
        guard currentGroups.groups == source.groups, currentGroups.duplicateGroups == source.duplicateGroups,
              destination.isEmpty || currentGroups.groups.contains(where: { $0.groupID.utf8.elementsEqual(destination.utf8) }),
              let space = host.work.workspaces.first(where: { $0.workspaceID == workspaceID }),
              space.projectID == projectID, space.createdMs == createdMs, space.groupID.utf8.elementsEqual(previous.utf8),
              PhoneRoot.isListed(space), !host.work.isChiefWorkspace(workspaceID) else {
            throw PhoneCreateError(message: "The workspace or groups changed. Choose a group again.")
        }
        try await connection.changeGroup(self)
        guard model.connection(ofRecord: source.recordID) === connection,
              let current = model.hosts.first(where: { $0.id == source.recordID }),
              source.isLive(on: current, connection: connection) else { throw Self.disconnected }
    }

    static let disconnected = PhoneCreateError(message: "The connection changed. Check the workspace’s group and try again.")
}

private extension Connection {
    func changeGroup(_ move: PhoneDrawerGroupMove) async throws {
        guard connectionVersion != nil else { throw PhoneDrawerGroupMove.disconnected }
        var request = BNSetWorkspaceGroup()
        request.workspaceID = move.workspaceID
        request.groupID = move.destination
        let result = try await run(.setWorkspaceGroup(request))
        // The host stream owns the drawer. A late reply must not overwrite
        // a newer assignment already received on that stream.
        switch result.result {
        case .workspace(let space) where space.workspaceID == move.workspaceID && space.projectID == move.projectID
            && space.createdMs == move.createdMs && space.groupID.utf8.elementsEqual(move.destination.utf8):
            return
        case .error(let error): throw CommandError(code: error.code, message: error.message)
        default: throw PhoneCreateError(message: "\(move.source.machine) did not confirm the requested group.")
        }
    }
}

@MainActor @Observable
final class PhoneDrawerGroupMover {
    private(set) var pending: PhoneDrawerGroups?
    var failure: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    func start(_ move: PhoneDrawerGroupMove, using send: @escaping @MainActor (PhoneDrawerGroupMove) async throws -> Void) {
        guard pending == nil else { return }
        pending = move.source
        failure = nil
        task = Task { [weak self] in
            defer {
                self?.pending = nil
                self?.task = nil
            }
            do {
                try Task.checkCancellation()
                try await send(move)
                try Task.checkCancellation()
            } catch {
                let log = Logger(subsystem: "com.marclamy.bastion", category: "phone-groups")
                log.error("Changing workspace group failed: \(String(describing: error), privacy: .private)")
                self?.failure = Task.isCancelled ? PhoneDrawerGroupMove.disconnected.message
                    : PhoneCreateError.of(error, host: move.source.machine).message
            }
        }
    }

    /// Connection.run otherwise resends a pending change on reconnect.
    func follow(_ hosts: [PhoneDrawerGroups]) {
        guard let pending else { return }
        let current = hosts.first { $0.recordID == pending.recordID }
        if current?.hostID != pending.hostID || current?.epoch != pending.epoch || current?.connectionID != pending.connectionID {
            task?.cancel()
        }
    }
}
