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

    struct Review: Equatable {
        let pair: [Target]
        let plan: AgentSetupPlan?
        let feedback: String?
        fileprivate let clocks: [PhoneModel.HostClock]
        fileprivate let revision: UUID
    }

    enum Action {
        case check, move(String, up: Bool), skip(String), restore(String), copy(String)
    }

    private(set) var revision = UUID()
    private var checkedClocks: [PhoneModel.HostClock]?
    private var edited: AgentSetupPlan?
    private var feedback: String?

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
        revision = UUID()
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
        checkedClocks = nil
        edited = nil
        feedback = nil
        revision = UUID()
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
        clear()
        target = shown
        checkedClocks = clocks(for: shown, model: model)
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
                && (checkedClocks == nil || clocks(for: shown, model: model) == checkedClocks)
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

    private func clocks(for pair: [Target], model: PhoneModel) -> [PhoneModel.HostClock]? {
        var clocks: [PhoneModel.HostClock] = []
        for item in pair {
            var source = item.link.source
            source.epoch = item.link.epoch
            guard BastionID.isValid(source.hostID), BastionID.isValid(item.link.device),
                  let clock = model.turnClock(on: source)?.host else { return nil }
            clocks.append(clock)
        }
        return clocks
    }

    func review(for pair: [Target], machines: [PhoneMachineRow], model: PhoneModel) -> Review? {
        guard !busy, let left = pair.first, let right = pair.last, left.mac.id != right.mac.id,
              selection(Self.options(machines, model: model)) == pair,
              let clocks = clocks(for: pair, model: model) else { return nil }
        let results = currentResults(for: pair, machines: machines, model: model)
        var plan: AgentSetupPlan?
        if clocks == checkedClocks, let first = results[left.mac.id], let second = results[right.mac.id] {
            if let edited, edited.first == first, edited.second == second {
                plan = edited
            } else {
                plan = AgentSetupPlan(first: first, second: second)
            }
        }
        return Review(pair: pair, plan: plan, feedback: plan == edited ? feedback : nil,
                      clocks: clocks, revision: revision)
    }

    /// A cached recheck may return exactly the same rows. Old buttons still belong to the previous review.
    func apply(_ action: Action, to shown: Review, machines: [PhoneMachineRow], model: PhoneModel,
               write: @MainActor (String) -> Bool = PhoneAgentSetupPlan.write) {
        guard review(for: shown.pair, machines: machines, model: model) == shown else { return }
        if case .check = action {
            check(shown.pair, machines: machines, model: model)
            return
        }
        guard var plan = shown.plan else { return }
        var message: String?
        switch action {
        case .check: return
        case .move(let id, let up): plan.move(id, up: up)
        case .skip(let id): plan.skip(id)
        case .restore(let id): plan.restore(id)
        case .copy(let id):
            guard let step = plan.steps.first(where: { $0.id == id }),
                  let command = AgentInstall.commands[id], command == step.command else { return }
            message = write(command) ? "Copied the \(step.name) install command on this iPhone."
                : "Couldn’t copy the \(step.name) install command."
        }
        revision = UUID()
        edited = plan
        feedback = message
    }
}
