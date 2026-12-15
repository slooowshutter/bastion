import BastionKit
import SwiftUI

enum PhoneToolActivity {
    typealias Window = HourlyToolActivity.Window
    typealias Counts = HourlyToolActivity.Counts

    struct Identity: Equatable, Sendable {
        let recordID: String
        let hostID: String
        let connection: ObjectIdentifier
        let generation: Int
        var epoch: UInt32?
    }

    struct Source: Sendable {
        let identity: Identity
        let query: @Sendable (Window) async throws -> BNUsageReport
        var today: (@Sendable (PhoneToday.Window) async throws -> BNUsageReport)?
    }

    struct Host: Identifiable {
        let id: String
        let name: String
        let source: Source?
        let unavailable: String
    }

    @MainActor static func hosts(
        _ home: PhoneHomeValues, shown: Bool, source: @MainActor (String) -> PhoneUsageSource?
    ) -> [Host]? {
        guard shown else { return nil }
        let machines = home.machines
        var paired: Set<String> = []
        var connections: Set<ObjectIdentifier> = []
        var records: Set<String> = []
        var result: [Host] = []
        for (index, machine) in machines.enumerated() where records.insert(machine.id).inserted {
            let name = machine.machine.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = machines.count(where: { $0.machine.name == name }) > 1 ? "\(name) (\(index + 1))" : name
            func unavailable(_ note: String) {
                result.append(Host(id: machine.id, name: name.isEmpty ? "Unnamed Mac" : title, source: nil, unavailable: note))
            }
            guard !machine.id.isEmpty, !name.isEmpty, machines.count(where: { $0.id == machine.id }) == 1
            else { unavailable("Unclear Mac identity"); continue }
            guard machine.link == .connected else { unavailable(machine.stateWord); continue }
            guard home.syncedRecordIDs?.contains(machine.id) != false else { unavailable("Catching up…"); continue }
            guard let usage = source(machine.id), usage.now.timeIntervalSince1970 > 0, usage.now < .distantFuture,
                let tools = usage.tools, tools.identity.recordID == machine.id,
                usage.connectionID == tools.identity.connection, !tools.identity.hostID.isEmpty
            else { unavailable("Not available"); continue }
            guard paired.insert(tools.identity.hostID).inserted, connections.insert(tools.identity.connection).inserted
            else { unavailable("Already listed"); continue }
            result.append(Host(id: machine.id, name: title, source: tools, unavailable: ""))
        }
        return result
    }
}
