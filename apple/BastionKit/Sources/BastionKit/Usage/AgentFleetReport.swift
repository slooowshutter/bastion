import Foundation

/// The owner selects a set of leads on one Mac. Each chat contributes to exactly one family.
public struct AgentFleetReport: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public let branches: [AgentBranchReport.Request]
        fileprivate let owner: [String: Int]
        let query: BNUsageQuery

        public init?(branches: [AgentBranchReport.Request]) {
            guard let first = branches.first, branches.count <= Limits.usageRowsMax,
                  var query = first.query,
                  let workspace = query.filter.firstIndex(where: { $0.key == .workspace }),
                  let chat = query.filter.firstIndex(where: { $0.key == .chat }) else { return nil }
            var owner = [String: Int]()
            var identities = [String: (project: String, created: UInt64)]()
            var workspaces = [String]()
            var chats = [String]()
            for (index, branch) in branches.enumerated() {
                guard let space = branch.leadWorkspace(onDayOf: first),
                      branch.chatIDs.count <= Limits.usageRowsMax - chats.count else { return nil }
                if let previous = identities[space.id] {
                    guard previous.project == space.project, previous.created == space.created else { return nil }
                } else {
                    identities[space.id] = (space.project, space.created)
                    workspaces.append(space.id)
                }
                for id in branch.chatIDs {
                    guard owner.updateValue(index, forKey: id) == nil else { return nil }
                    chats.append(id)
                }
            }
            // The first lead may have been created after another lead finished its work.
            query.fromMs = first.interval.lowerBound
            query.filter[workspace].values = workspaces
            query.filter[chat].values = chats
            self.query = query
            self.owner = owner
            self.branches = branches
        }
    }

    public let request: Request
    public let hostID: String
    private let families: [AgentBranchReport]
    private let totals: AgentBranchReport.Totals

    init?(_ report: BNUsageReport, request: Request, hostID: String) throws {
        guard ChatToolAccess.validID(hostID), !report.cut, report.rows.count <= Limits.usageRowsMax,
              report.priceCoverage.isEmpty, report.dayCoverage.isEmpty, report.workspaceModels.isEmpty,
              report.unknownFields.data.isEmpty else { return nil }
        var grouped = [Int: [BNUsageRow]]()
        var remaining = Limits.usageReportBytes
        for row in report.rows {
            guard let index = request.owner[row.chatID], row.unknownFields.data.isEmpty else { return nil }
            // The host charges the encoded rows, excluding the enclosing message.
            let bytes = try row.serializedData().count
            guard bytes <= remaining else { return nil }
            remaining -= bytes
            grouped[index, default: []].append(row)
        }

        var families = [AgentBranchReport]()
        var totals = AgentBranchReport.Totals()
        for (index, branch) in request.branches.enumerated() {
            let part = BNUsageReport.with { $0.rows = grouped[index] ?? [] }
            guard let family = AgentBranchReport(part, request: branch, hostID: hostID),
                  let lead = family.leadTotals, totals.add(lead) else { return nil }
            families.append(family)
        }
        self.request = request
        self.hostID = hostID
        self.families = families
        self.totals = totals
    }

    public var summary: String { totals.summary(today: true) }

    public func summary(for chatID: String, includingChildren: Bool) -> String? {
        guard let index = request.owner[chatID] else { return nil }
        return families[index].summary(for: chatID, includingChildren: includingChildren)
    }
}
