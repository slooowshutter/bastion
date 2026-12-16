import BastionKit
import Foundation
import Observation

/// Keep only a display projection between checks. Agent definitions can contain environment values.
@MainActor @Observable
final class PhoneToolsComparisonChecks {
    struct Target: Equatable {
        let link: PhoneMachineLink.ID
        let registry: Int
        let mac: DashboardCheckMac
    }

    private(set) var pair: DashboardCheckPair?
    private(set) var notice: String?
    private var target: [Target] = []
    private var report: [String: DashboardCheckMac] = [:]
    private var task: Task<Void, Never>?
    var busy: Bool { task != nil }

    static func options(_ machines: [PhoneMachineRow], model: PhoneModel) -> [Target] {
        let links = machines.compactMap { row -> PhoneMachineLink? in
            let id = row.recordID
            guard machines.count(where: { $0.recordID == id }) == 1,
                  let connection = model.connection(ofRecord: id),
                  let link = PhoneMachineLink(id, hosts: model.hosts, connection: connection,
                                              generation: model.modelListsConnection[id, default: 0]),
                  link.matches(row) else { return nil }
            return link
        }
        let unique = links.filter { candidate in
            links.count(where: { $0.connection === candidate.connection }) == 1
        }
        let names = DashboardCheckMac.names(unique.map { $0.host.record.name })
        return zip(unique, names).map { link, name in
            let agents = link.host.work.agents
            return Target(link: link.id, registry: agents.hashValue,
                          mac: DashboardCheckMac(id: link.host.id, name: name, agents: agents))
        }
    }

    func selection(_ options: [Target]) -> [Target] {
        guard let pair = DashboardCheckPair(options.map(\.mac), previous: pair),
              let left = options.first(where: { $0.mac.id == pair.first }),
              let right = options.first(where: { $0.mac.id == pair.second }) else { return [] }
        return [left, right]
    }

    func select(_ id: String, first: Bool, from options: [Target]) {
        guard !busy, options.contains(where: { $0.mac.id == id }),
              let current = DashboardCheckPair(options.map(\.mac), previous: pair) else { return }
        let next = current.selecting(id, first: first)
        guard next != current else { return }
        pair = next
        reconcile(options)
    }

    func reconcile(_ options: [Target]) {
        pair = DashboardCheckPair(options.map(\.mac), previous: pair)
        if !target.isEmpty, selection(options) != target { clear(stale: true) }
    }

    func clear(stale: Bool = false) {
        task?.cancel()
        task = nil
        target = []
        report = [:]
        notice = stale ? "The selection or connection changed. Check again." : nil
    }

    func results(for selection: [Target]) -> [String: DashboardCheckMac] {
        selection == target ? report : [:]
    }

    func currentResults(for pair: [Target], machines: [PhoneMachineRow], model: PhoneModel) -> [String: DashboardCheckMac] {
        let checked = results(for: pair)
        guard !checked.isEmpty, selection(Self.options(machines, model: model)) == pair else { return [:] }
        var current = checked
        for item in pair {
            let id = item.mac.id
            guard let mac = checked[id], let host = model.hosts.first(where: { $0.id == id }) else { return [:] }
            current[id] = mac.withWorkspaceWarnings(in: host.work)
        }
        return current
    }

    func check(_ shown: [Target], machines: [PhoneMachineRow], model: PhoneModel) {
        guard !busy, !shown.isEmpty, selection(Self.options(machines, model: model)) == shown else { return }
        target = shown
        report = [:]
        notice = nil
        task = Task {
            let values = await collect(shown, machines: machines, model: model)
            guard !Task.isCancelled else { return }
            guard let values else { clear(stale: true); return }
            report = values
            task = nil
        }
    }

    private func collect(_ shown: [Target], machines: [PhoneMachineRow],
                         model: PhoneModel) async -> [String: DashboardCheckMac]? {
        // Compare both exact registries for the whole request, including while checking the other Mac.
        let agents = shown.map { item in model.hosts.first(where: { $0.id == item.mac.id })?.work.agents }
        func current() -> Bool {
            !Task.isCancelled && selection(Self.options(machines, model: model)) == shown
                && zip(shown, agents).allSatisfy { item, registry in
                    model.hosts.first(where: { $0.id == item.mac.id })?.work.agents == registry
                }
        }
        var values: [String: DashboardCheckMac] = [:]
        var failed = false
        for (item, registry) in zip(shown, agents) {
            let id = item.mac.id
            guard current(), let registry, let connection = model.connection(ofRecord: id) else { return nil }
            var checks = item.mac.checks
            for kind in AgentKinds.all where checks[kind.builtInID] == .unchecked {
                guard current(), let agent = registry.first(where: { $0.agentID == kind.builtInID }) else { return nil }
                let source = item.link.source
                do {
                    checks[kind.builtInID] = try await connection.checkAgent(
                        agent, generation: item.link.commandGeneration, expectedHostID: source.hostID)
                } catch {
                    failed = true
                }
                guard current() else { return nil }
            }
            values[id] = DashboardCheckMac(id: id, name: item.mac.name, checks: checks)
        }
        notice = failed ? "Some checks were unavailable. Refresh to try again." : nil
        return values
    }
}
