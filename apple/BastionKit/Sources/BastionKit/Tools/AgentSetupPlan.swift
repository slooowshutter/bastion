import Foundation

/// A local checklist for the second Mac. Only another check can establish what changed.
public struct AgentSetupPlan: Equatable, Sendable {
    public struct Step: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let command: String
        public let warning: String?
    }

    public let first: DashboardCheckMac
    public let second: DashboardCheckMac
    public private(set) var steps: [Step] = []
    public private(set) var skipped: [Step] = []
    public private(set) var loggedOut: [String] = []

    public init?(first: DashboardCheckMac, second: DashboardCheckMac) {
        // Comparison supplies disambiguated display names even for two Macs named alike.
        let labels = [first, second].map {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        guard ChatToolAccess.validID(first.id), ChatToolAccess.validID(second.id), first.id != second.id,
              !labels.contains(""), labels[0] != labels[1] else { return nil }

        self.first = first
        self.second = second
        for kind in AgentKinds.all where !kind.builtInID.isEmpty {
            let id = kind.builtInID
            guard let target = second.checks[id] else { continue }
            if kind.kind == .codex, case .found(_, .loggedOut?) = target {
                loggedOut.append(kind.name)
            }
            guard target == .missing, case .found? = first.checks[id],
                  let command = AgentInstall.commands[id] else { continue }
            steps.append(Step(id: id, name: kind.name, command: command, warning: second.workspaceWarnings[id]))
        }
    }

    public mutating func move(_ id: String, up: Bool) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        let next = up ? index - 1 : index + 1
        guard steps.indices.contains(next) else { return }
        steps.swapAt(index, next)
    }

    public mutating func skip(_ id: String) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        skipped.append(steps.remove(at: index))
    }

    public mutating func restore(_ id: String) {
        guard let index = skipped.firstIndex(where: { $0.id == id }) else { return }
        steps.append(skipped.remove(at: index))
    }
}
