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
    public private(set) var workspaceWarnings: [String: String] = [:]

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

    /// Regenerate from this Mac's current snapshot. A chat's assignment does not
    /// establish that an agent ran, caused a failure, or needs any particular login.
    @MainActor public func withWorkspaceWarnings(in work: WorkState) -> Self {
        var result = Self(id: id, name: name, checks: checks)
        let missing = AgentKinds.all.filter {
            !$0.builtInID.isEmpty && checks[$0.builtInID] == .missing
                && DashboardAgentCheck.read($0, in: work.agents, statuses: [:]) == .unchecked
        }
        guard !missing.isEmpty, ChatToolAccess.validID(id), let machine = Self.names([name]).first else { return result }
        let chats = Dictionary(grouping: work.chats, by: \.chatID)
        let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        for kind in missing {
            var assigned = Set<String>()
            var first: (BNWorkspace, BNProject)?
            var failed: (BNWorkspace, BNProject)?
            for chat in work.chats where chat.agent == kind.builtInID {
                guard BastionID.isValid(chat.chatID), chats[chat.chatID]?.count == 1,
                      BastionID.isValid(chat.workspaceID), let rows = spaces[chat.workspaceID], rows.count == 1,
                      let space = rows.first, space.state == .ready, !space.hasError, space.archivedMs == 0,
                      space.moveID.isEmpty, space.movedToHostID.isEmpty, space.movedMs == 0, space.chiefThreadID.isEmpty,
                      space.createdMs > 0, space.createdMs <= chat.createdMs,
                      BastionID.isValid(space.projectID), let owners = projects[space.projectID], owners.count == 1,
                      let project = owners.first, project.kind == .folder || project.kind == .git, !project.chief,
                      project.createdMs > 0, project.createdMs <= space.createdMs,
                      work.chief.home?.workspaceID != space.workspaceID, work.chief.home?.projectID != project.projectID else { continue }
                switch chat.state {
                case .unspecified, .UNRECOGNIZED: continue
                default: break
                }
                assigned.insert(space.workspaceID)
                if first == nil { first = (space, project) }
                if failed == nil, chat.recordedTurnOutcome?.status == .failed, !chat.failureIsSetAside {
                    failed = (space, project)
                }
            }
            guard let (space, project) = failed ?? first else { continue }
            let title = Self.display(space.title) ?? Self.display(space.name) ?? "An open workspace"
            let lead = Self.display(project.name).map { "\($0) › \(title)" } ?? title
            let subject = assigned.count == 1 ? "\(lead) has" : "\(lead) and \(assigned.count - 1) more have"
            result.workspaceWarnings[kind.builtInID] = "\(machine) · \(subject) a chat assigned to \(kind.name)."
        }
        return result
    }

    private static func display(_ raw: String) -> String? {
        guard let name = OrganizationAccounts.display(raw), !name.contains("@"),
              !ToolCallText.sensitive(raw), !BastionID.isValid(name) else { return nil }
        return name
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

    /// A verified difference can coexist with a missing check, such as an unknown version.
    @MainActor public static func setupSummary(from first: DashboardCheckMac, to second: DashboardCheckMac) -> String? {
        guard !first.id.isEmpty, !second.id.isEmpty, first.id != second.id else { return nil }
        let rows = Self.rows(first, second)
        guard !rows.isEmpty else { return nil }
        let names = DashboardCheckMac.names([first.name, second.name])
        var missing = [String]()
        var extra = [String]()
        var versions = [String]()
        var incomplete = [String]()
        var login: String?
        for row in rows {
            if !row.first.complete || !row.second.complete { incomplete.append(row.name) }
            switch (row.first, row.second) {
            case (.found, .missing): missing.append(row.name)
            case (.missing, .found): extra.append(row.name)
            case let (.found(left, a), .found(right, b)):
                if let left, let right, left != right { versions.append(row.name) }
                if a == .loggedIn && b == .loggedOut { login = "Signed out · \(row.name)" }
                if a == .loggedOut && b == .loggedIn { login = "Signed in · \(row.name)" }
            default: break
            }
        }
        var lines = [String]()
        if !missing.isEmpty { lines.append("Missing · " + missing.joined(separator: ", ")) }
        if !extra.isEmpty { lines.append("Also installed · " + extra.joined(separator: ", ")) }
        if !versions.isEmpty { lines.append("Version differs · " + versions.joined(separator: ", ")) }
        if let login { lines.append(login) }
        if !incomplete.isEmpty { lines.append("Incomplete checks · " + incomplete.joined(separator: ", ")) }
        if lines.isEmpty { return "The last checks match on \(names[1]) and \(names[0])." }
        return "Last checks on \(names[1]) compared with \(names[0])\n" + lines.joined(separator: "\n")
    }
}
