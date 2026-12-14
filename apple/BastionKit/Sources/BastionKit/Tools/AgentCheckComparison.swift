import Foundation

/// Only the built-in entries have an identity shared by different hosts (part 5, 3.2).
/// In particular, two entries named "Codex" need not even run the same program.
public enum DashboardAgentCheck: Equatable, Sendable {
    case unregistered, unchecked, missing, ambiguous, unknown
    case found(version: String?, login: BNAgentLogin?)

    public static func read(_ kind: AgentKind, in agents: [BNAgent], statuses: [String: BNAgentStatus]) -> Self {
        let id = kind.builtInID
        let entries = agents.filter { $0.agentID == id || ($0.builtIn && $0.kind == kind.kind && $0.flavor == kind.flavor) }
        guard let entry = entries.first else { return .unregistered }
        guard entries.count == 1 else { return .ambiguous }
        guard entry.builtIn, entry.agentID == id, entry.kind == kind.kind, entry.flavor == kind.flavor,
              !entry.hasModelProvider else { return .unknown }
        guard let status = statuses[id] else { return .unchecked }
        guard status.agentID == id, !statuses.contains(where: { $0.key != id && $0.value.agentID == id }) else { return .ambiguous }
        guard status.found else { return .missing }
        let login: BNAgentLogin? = kind.kind == .codex ? status.login : nil
        return .found(version: safeVersion(status.version), login: login)
    }

    public static func safeVersion(_ value: String) -> String? {
        guard value.utf8.count <= Limits.eventNameMaxBytes, value.wholeMatch(of: /[0-9]+(?:\.[0-9]+)*/) != nil else { return nil }
        return value
    }

    public var text: String {
        switch self {
        case .unregistered: return "Not registered"
        case .unchecked: return "Not checked"
        case .missing: return "Not installed"
        case .ambiguous: return "Ambiguous check"
        case .unknown: return "Unverified entry"
        case .found(let version, let login):
            let value = version ?? "Version unknown"
            switch login {
            case nil: return value
            case .loggedIn: return "\(value) · Logged in"
            case .loggedOut: return "\(value) · Not logged in"
            default: return "\(value) · Login unknown"
            }
        }
    }

    public var complete: Bool {
        switch self {
        case .missing: true
        case .found(let version, let login): version != nil && (login == nil || login == .loggedIn || login == .loggedOut)
        default: false
        }
    }
}

public struct DashboardCheckMac: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let checks: [String: DashboardAgentCheck]

    public init(id: String, name: String, checks: [String: DashboardAgentCheck]) {
        self.id = id
        self.name = name
        self.checks = checks
    }

    public init(id: String, name: String, agents: [BNAgent], statuses: [String: BNAgentStatus] = [:]) {
        var checks: [String: DashboardAgentCheck] = [:]
        for kind in AgentKinds.all where !kind.builtInID.isEmpty {
            checks[kind.builtInID] = .read(kind, in: agents, statuses: statuses)
        }
        self.init(id: id, name: name, checks: checks)
    }

    @MainActor public static func names(_ labels: [String]) -> [String] {
        let names = labels.map { label -> String in
            let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !ToolCallText.sensitive(name), DeviceRequests.escaped(name) == name,
                  name.rangeOfCharacter(from: CharacterSet(charactersIn: "@/\\:")) == nil else { return "Mac" }
            return name
        }
        let unique = Set(names.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }).count == names.count
        return names.enumerated().map { unique ? $0.element : "\($0.offset + 1) · \($0.element)" }
    }
}

public struct DashboardCheckPair: Equatable, Sendable {
    public var first: String
    public var second: String

    public init?(_ macs: [DashboardCheckMac], previous: Self?) {
        guard macs.count > 1 else { return nil }
        let ids = macs.map(\.id)
        let kept = previous.flatMap { ids.contains($0.second) ? $0.second : nil }
        guard let left = previous.flatMap({ ids.contains($0.first) ? $0.first : nil }) ?? ids.first(where: { $0 != kept }),
              let right = kept ?? ids.first(where: { $0 != left }) else { return nil }
        first = left
        second = right
    }

    public func selecting(_ id: String, first selectFirst: Bool) -> Self {
        var next = self
        if id == (selectFirst ? second : first) {
            (next.first, next.second) = (second, first)
        } else if selectFirst {
            next.first = id
        } else {
            next.second = id
        }
        return next
    }
}

public struct DashboardCheckRow: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let first: DashboardAgentCheck
    public let second: DashboardAgentCheck

    public enum Result: String, Sendable {
        case same = "Same"
        case different = "Different"
        case incomplete = "Incomplete"
    }

    public var result: Result {
        if first.complete && second.complete { return first == second ? .same : .different }
        switch (first, second) {
        case (.missing, .found), (.found, .missing): return .different
        case let (.found(left, a), .found(right, b)):
            if let left, let right, left != right { return .different }
            if (a == .loggedIn && b == .loggedOut) || (a == .loggedOut && b == .loggedIn) { return .different }
            return .incomplete
        default: return .incomplete
        }
    }

    public static func rows(_ first: DashboardCheckMac, _ second: DashboardCheckMac) -> [Self] {
        AgentKinds.all.compactMap { kind in
            let id = kind.builtInID
            guard let left = first.checks[id], let right = second.checks[id],
                  left != .unregistered || right != .unregistered else { return nil }
            return Self(id: id, name: kind.name, first: left, second: right)
        }
    }
}
