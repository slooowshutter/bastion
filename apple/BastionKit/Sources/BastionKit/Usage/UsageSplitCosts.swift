import Foundation

/// A split of reported Claude costs on one Mac. Provider limits do not
/// attribute workspaces, and the host cannot count turns missing a price.
public struct UsageSplitCosts: Equatable, Sendable {
    /// Compare a fresh request and the live connection with the originals
    /// before using a reply. Keep only the identities used to resolve rows.
    public struct Request: Equatable, Sendable {
        public static let sessionHours = 5
        public let fromMs: UInt64
        public let toMs: UInt64
        public let groupBy: [UsageKeyName] = [.organization, .agent, .account, .model, .workspace]
        public let period: String

        fileprivate let point: LimitPoint
        fileprivate let organizationID: String
        private let accountID: String
        private let ownerCreatedMs: UInt64
        fileprivate let agents: [String: BNAgentKind]
        fileprivate let spaces: [String: Space]

        fileprivate struct Space: Equatable, Sendable {
            let projectID: String
            let projectCreatedMs: UInt64
            let createdMs: UInt64
            let title: String
        }

        public init?(point: LimitPoint, cut: Bool, in work: WorkState, now: Date) {
            let hours: Int
            switch point.window {
            case "session":
                hours = Self.sessionHours
                period = "\(hours)-hour window"
            case "weekly_all":
                let days = 7
                hours = days * 24
                period = "\(days)-day window"
            default:
                // No authoritative mapping from model IDs to restricted windows.
                return nil
            }
            let width = Measurement(value: Double(hours), unit: UnitDuration.hours).converted(to: .milliseconds)
            let reset = Date(timeIntervalSince1970: Double(point.resetsAtMs) / 1000)
            guard !cut, point.kind == AgentKinds.claude.id, let percent = point.usedPercent, percent <= 100,
                  UsageAllowance(percent: percent, reset: reset, now: now) != nil,
                  let span = UInt64(exactly: width.value), point.resetsAtMs >= span,
                  point.tsMs > 0, point.tsMs >= point.resetsAtMs - span, point.tsMs < point.resetsAtMs,
                  Date(timeIntervalSince1970: Double(point.tsMs) / 1000) <= now,
                  let owner = OrganizationAccounts.claudeOwner(of: point.account, in: work.organizations),
                  owner.createdMs <= point.tsMs,
                  let account = owner.accounts.first(where: { $0.agent == point.kind && $0.name == point.account })
            else { return nil }

            var kinds: [String: BNAgentKind] = [:]
            for agent in work.agents {
                guard agent.agentID.utf8.count <= Limits.agentIdMax,
                      agent.agentID.wholeMatch(of: /[a-z][a-z0-9-]*/) != nil,
                      AgentKinds.of(agent) != nil, agent.kind != .claude || !agent.hasModelProvider,
                      kinds.updateValue(agent.kind, forKey: agent.agentID) == nil else { return nil }
            }
            guard kinds.values.contains(.claude) else { return nil }

            let projects = Dictionary(grouping: work.projects, by: \.projectID)
            let workspaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
            var spaces: [String: Space] = [:]
            for (id, matches) in workspaces {
                guard matches.count == 1, let space = matches.first, BastionID.isValid(id),
                      let group = projects[space.projectID], group.count == 1, let project = group.first,
                      BastionID.isValid(project.projectID), project.organizationID == owner.organizationID,
                      space.createdMs <= point.tsMs, project.createdMs <= point.tsMs,
                      !space.name.isEmpty || !space.title.isEmpty else { continue }
                spaces[id] = Space(projectID: project.projectID, projectCreatedMs: project.createdMs,
                                   createdMs: space.createdMs, title: space.label)
            }
            guard !spaces.isEmpty else { return nil }
            self.spaces = spaces
            agents = kinds
            self.point = point
            organizationID = owner.organizationID
            accountID = account.accountID
            ownerCreatedMs = owner.createdMs
            fromMs = point.resetsAtMs - span
            // usage_query's upper bound is exclusive. Include the sample's millisecond.
            toMs = point.tsMs + 1
        }
    }

    public struct Part: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let amount: Double
        public let offset: Double
        public let width: Double

        public var readout: String {
            let format = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0...1))
            var share = width.formatted(format)
            if share == Double(0).formatted(format) { share = "<1%" }
            if width < 1, share == Double(1).formatted(format) { share = ">99%" }
            return "\(title) · \(WorkspaceSpend.dollars(amount)) · \(share) of reported cost"
        }
    }

    public let parts: [Part]
    public let total: Double
    public let summary: String
    public let note = "Shares cover Claude costs reported on this Mac through the latest limit reading. Activity elsewhere and unpriced turns are missing."

    public init?(_ report: BNUsageReport, request: Request) {
        guard !report.cut else { return nil }
        var totals: [String: Double] = [:]
        var seen = Set<[String]>()
        for row in report.rows {
            let keys = row.keys
            guard keys.count == request.groupBy.count else { return nil }
            guard keys[0] == request.organizationID, keys[2] == request.point.account else { continue }
            // Turn keys use agent entry IDs. Limit samples use vendor kinds.
            guard keys[2].utf8.elementsEqual(request.point.account.utf8), let kind = request.agents[keys[1]] else { return nil }
            guard kind == .claude else { continue }
            let model = keys[3], id = keys[4], cost = row.costReportedUsd
            guard !model.isEmpty, model.lowercased() != "unknown",
                  !model.unicodeScalars.contains(where: {
                      $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0.properties.isBidiControl
                  }),
                  request.spaces[id] != nil, seen.insert(keys).inserted,
                  row.turns > 0, row.sharedTurns <= row.turns, cost.isFinite, cost > 0 else { return nil }
            totals[id, default: 0] += cost
        }
        let values = totals.keys.sorted().map { id in
            var value = UsageRowValue(keys: [id])
            value.costUsd = totals[id, default: 0]
            return value
        }
        guard let breakdown = WorkspaceBreakdown(rows: values, cut: false, partial: false),
              !breakdown.costPartial, let total = breakdown.totalCost else { return nil }
        var titles = Set<String>()
        var parts: [Part] = []
        for row in breakdown.rows(by: .cost) {
            guard let amount = row.cost, let title = request.spaces[row.id]?.title,
                  OrganizationAccounts.display(title) == title, titles.insert(title.lowercased()).inserted, row.offset + row.width > row.offset else { return nil }
            parts.append(Part(id: row.id, title: title, amount: amount, offset: row.offset, width: row.width))
        }
        self.parts = parts
        self.total = total
        summary = "\(request.period) · \(WorkspaceSpend.dollars(total)) reported"
    }
}
