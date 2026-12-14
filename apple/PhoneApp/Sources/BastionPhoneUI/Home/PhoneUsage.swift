import BastionKit
import Foundation
import Observation
import os

enum PhoneUsagePeriod: String, CaseIterable, Sendable {
    case today = "Today"
    case week = "This week"
}

/// Tokens belong to the calendar period on the phone. A current limit
/// window can have started before this Monday, so read a full week for it.
struct PhoneUsageRange: Sendable {
    let tokensFromMs: UInt64
    let limitsFromMs: UInt64
    let toMs: UInt64
    let offsetMinutes: Int

    init(previous: Range<UInt64>, timeZone: TimeZone) {
        tokensFromMs = previous.lowerBound
        limitsFromMs = previous.lowerBound
        toMs = previous.upperBound
        let date = Date(timeIntervalSince1970: Double(toMs) / 1000)
        offsetMinutes = timeZone.secondsFromGMT(for: date) / 60
    }

    init(_ period: PhoneUsagePeriod, now: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? day
        func ms(_ date: Date) -> UInt64 { UInt64(max(0, date.timeIntervalSince1970 * 1000)) }
        tokensFromMs = ms(period == .today ? day : week)
        limitsFromMs = ms(calendar.date(byAdding: .weekOfYear, value: -1, to: now) ?? week)
        toMs = ms(now)
        offsetMinutes = timeZone.secondsFromGMT(for: now) / 60
    }
}

struct PhoneUsageSource: Sendable {
    var connectionID: ObjectIdentifier?
    var now: Date
    var workspaces: [BNWorkspace] = []
    var organizations: [BNOrganization] = []
    var activeClaude: String?
    let limits: @Sendable (PhoneUsageRange) async throws -> BNLimitSamples
    let tokens: @Sendable (PhoneUsageRange) async throws -> BNUsageReport
    var tools: PhoneToolActivity.Source?
    var models: PhoneModelSpendSource?
    var daily: PhoneUsageDailySource?
    var turns: PhoneWorkspaceTurnsSource?
    var homeLimits: (id: PhoneModelSpendSource.ID, current: @MainActor @Sendable () -> Bool)?
    var split: PhoneUsageSplitSource?
    var accountSwitch: (@MainActor @Sendable (String) -> AccountSwitchAction.Target?)?
    var resetDefaults: (@MainActor @Sendable (PhoneMachineRow) -> [UsageChange<ResetDefault>.Target]?)?
    var waiting: (@MainActor @Sendable () -> [UsageWaitAction.Target]?)?

    @MainActor
    static func live(recordID: String, model: PhoneModel, home: Bool = false) -> Self? {
        guard let host = model.hosts.first(where: { $0.id == recordID }), PhoneMachineRow.link(of: host) == .connected,
            !host.catchingUp, home || model.hosts.count(where: { $0.id == recordID }) == 1,
            let connection = model.connection(ofRecord: recordID)
        else { return nil }
        let current = model.chatRecordID == recordID && !host.catchingUp && !model.chatCatchingUp ? model.chat?.chatID : nil
        var source = Self(
            connectionID: ObjectIdentifier(connection), now: model.hostNow(of: recordID), workspaces: host.work.workspaces,
            organizations: host.work.organizations,
            activeClaude: current.flatMap { activeClaude(in: host.work, chatID: $0) },
            limits: { range in
                // One bucket gives Home just the last reading per account and window.
                try await connection.limitHistory(fromMs: range.limitsFromMs, toMs: range.toMs, bucketMs: home ? .max : 0)
            },
            tokens: { range in
                try await connection.usageQuery(
                    fromMs: range.tokensFromMs, toMs: range.toMs, groupBy: [.workspace], utcOffsetMinutes: range.offsetMinutes)
            })
        if !home {
            source.models = PhoneModelSpendSource.live(model, recordID: recordID)
            if let verified = source.models {
                if verified.id.epoch != nil {
                    if let link = PhoneMachineLink(recordID, hosts: model.hosts, connection: connection,
                                                   generation: verified.id.machine.generation)?.id,
                       link.source == verified.id.machine, link.epoch == verified.id.epoch {
                        source.resetDefaults = { row in
                            guard let live = PhoneMachineLink(recordID, hosts: model.hosts, connection: connection,
                                                              generation: model.modelListsConnection[recordID, default: 0]),
                                  live.id == link, live.matches(row) else { return nil }
                            return targets(on: model, verified: verified) { work in
                                work.organizations.compactMap { ResetDefault($0, in: work.organizations) }
                            }
                        }
                    }
                    source.daily = PhoneUsageDailySource.live(model, recordID: recordID)
                    source.turns = PhoneWorkspaceTurnsSource.live(model, recordID: recordID)
                    let owners = host.work.organizations
                    source.split = PhoneUsageSplitSource(
                        id: verified.id,
                        current: {
                            guard verified.current(), let host = model.hosts.first(where: { $0.id == recordID }),
                                  host.work.organizations == owners else { return nil }
                            return (host.work, model.hostNow(of: recordID))
                        },
                        query: { request in
                            try await connection.usageQuery(fromMs: request.fromMs, toMs: request.toMs,
                                                            groupBy: request.groupBy, utcOffsetMinutes: 0)
                        })
                }
                source.accountSwitch = { id in
                    targets(on: model, verified: verified) { work -> [AccountSwitch]? in
                        guard let owner = work.organizations.first(where: { $0.organizationID == id }),
                              let policy = AccountSwitch(owner, in: work.organizations) else { return nil }
                        return [policy]
                    }?.first
                }
                source.waiting = {
                    targets(on: model, verified: verified) { UsageWait.list(in: $0) }
                }
            }
        } else if let paired = host.record.firstHostID, !paired.isEmpty {
            let identity = PhoneToolActivity.Identity(
                recordID: recordID, hostID: paired, connection: ObjectIdentifier(connection),
                generation: model.modelListsConnection[recordID, default: 0], epoch: host.host.epoch)
            // Reuse the same generation check as Usage, without exposing a
            // model query or loading a token report on the Home limits path.
            if let verified = PhoneModelSpendSource.live(model, recordID: recordID) {
                source.homeLimits = (.init(machine: identity, epoch: identity.epoch), verified.current)
            }
            source.tools = .init(
                identity: identity,
                query: { window in
                    try await connection.usageQuery(
                        fromMs: window.fromMs, toMs: window.toMs, groupBy: [.dayHour, .source], utcOffsetMinutes: window.offsetMinutes)
                },
                today: { window in
                    try await connection.usageQuery(
                        fromMs: window.fromMs, toMs: window.toMs, groupBy: [.day], utcOffsetMinutes: window.offsetMinutes)
                })
        }
        return source
    }

    /// The switches use the current host stream and recheck pairing,
    /// generation and epoch without requiring a spend or limits query.
    @MainActor private static func targets<Policy: UsageLimitPolicy>(
        on model: PhoneModel, verified: PhoneModelSpendSource, policies: (WorkState) -> [Policy]?
    ) -> [UsageChange<Policy>.Target]? {
        let identity = verified.id.machine
        guard verified.current(), let host = model.hosts.first(where: { $0.id == identity.recordID }),
              let machine = OrganizationAccounts.display(host.record.name),
              model.hosts.count(where: { OrganizationAccounts.display($0.record.name)?.lowercased() == machine.lowercased() }) == 1,
              let connection = model.connection(ofRecord: identity.recordID), ObjectIdentifier(connection) == identity.connection
        else { return nil }
        return policies(host.work)?.map {
            .init(hostID: identity.hostID, machine: machine, connection: connection, policy: $0,
                  revision: identity.generation, epoch: verified.id.epoch)
        }
    }
}

struct PhoneUsageReport: Sendable {
    struct Window: Hashable, Sendable {
        let kind: String
        let account: String
        let name: String

        var title: String {
            let vendor = AgentKinds.of(id: kind)?.name ?? kind
            return [vendor, account.isEmpty ? "Account not reported" : account].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    struct Limit: Identifiable, Sendable {
        let id: Window
        let percent: Double?
        let reset: Date?
        let expired: Bool
        var point: LimitPoint?
    }

    struct Workspace: Equatable, Sendable {
        let name: String
        let tokens: UInt64?
    }

    var limits: [Limit] = []
    var workspaces: [Workspace] = []
    var breakdown: WorkspaceBreakdown?
    var workspaceSnapshot: [String: BNWorkspace] = [:]
    var limitsCut = false
    var tokensCut = false
    var limitsError: String?
    var tokensError: String?
    var models: PhoneModelSpendSource.Request?
    var daily: PhoneUsageDailySource.Target?
    var turns: PhoneWorkspaceTurnsSource?
    var limitOwners: [BNOrganization]?
    var limitSource: PhoneModelSpendSource.ID?
    var historyRevision: UUID?
    var uncertainWindows = Set<Window>()

    mutating func read(_ history: BNLimitSamples, now: Date, range: PhoneUsageRange? = nil) {
        limitsCut = history.cut
        uncertainWindows.removeAll()
        var latest: [Window: LimitPoint] = [:]
        for sample in history.samples {
            let point = LimitPoint(sample)
            let key = Window(kind: point.kind, account: point.account, name: point.window)
            if let previous = latest[key] {
                if previous.tsMs > point.tsMs { continue }
                if previous.tsMs < point.tsMs {
                    uncertainWindows.remove(key)
                } else if previous.usedPercent != point.usedPercent || previous.resetsAtMs != point.resetsAtMs
                            || !previous.account.utf8.elementsEqual(point.account.utf8)
                            || !previous.window.utf8.elementsEqual(point.window.utf8) {
                    uncertainWindows.insert(key)
                }
            }
            if let range, !(range.limitsFromMs..<range.toMs).contains(point.tsMs) { uncertainWindows.insert(key) }
            // These statuses block the account even when the percentage
            // suggests room (CONTRACTS-6, 9.2). Don't promise that balance.
            if sample.status == "limited" || sample.status == "rejected", let used = point.usedPercent, used < 100 {
                uncertainWindows.insert(key)
            }
            latest[key] = point
        }
        limits = latest.map { key, point in
            let date = Date(timeIntervalSince1970: Double(point.resetsAtMs) / 1000)
            let reset = point.resetsAtMs > 0 && date < .distantFuture ? date : nil
            let expired = reset.map { $0 <= now } ?? false
            let percent = point.usedPercent.flatMap { $0.isFinite && $0 >= 0 && !expired ? $0 : nil }
            return Limit(id: key, percent: percent, reset: reset, expired: expired,
                         point: history.cut || uncertainWindows.contains(key) ? nil : point)
        }.sorted { ($0.id.kind, $0.id.account, $0.id.name) < ($1.id.kind, $1.id.account, $1.id.name) }
    }

    mutating func read(_ report: BNUsageReport, workspaces known: [BNWorkspace]) {
        tokensCut = report.cut
        let rows = UsageRowValue.pricedRows(in: report)
        breakdown = WorkspaceBreakdown(rows: rows, cut: report.cut, partial: WorkspaceBreakdown.partialTokens(report))
        tokensError = breakdown == nil ? "The workspace report was invalid." : nil
        let groups = Dictionary(grouping: known, by: \.workspaceID)
        workspaceSnapshot.removeAll()
        workspaces = rows.map { row in
            let id = row.keys.first ?? ""
            if id != "unknown", !id.isEmpty, let matches = groups[id], matches.count == 1, let space = matches.first,
               id.utf8.elementsEqual(space.workspaceID.utf8) {
                workspaceSnapshot[id] = space
            }
            // The compact report retains its key for unresolved workspaces.
            // The screen uses only labels verified against the current stream.
            let name = workspaceSnapshot[id]?.label ?? (id.isEmpty ? "Unknown workspace" : id)
            return Workspace(name: name, tokens: row.tokens)
        }.sorted { ($0.tokens ?? 0) > ($1.tokens ?? 0) }
    }

    func workspaceNames(in current: [BNWorkspace]) -> [String: String] {
        let groups = Dictionary(grouping: current, by: \.workspaceID)
        return workspaceSnapshot.compactMapValues { original in
            guard let matches = groups[original.workspaceID], matches.count == 1, let space = matches.first,
                  original.workspaceID.utf8.elementsEqual(space.workspaceID.utf8),
                  original.projectID.utf8.elementsEqual(space.projectID.utf8), original.createdMs == space.createdMs,
                  original.label.utf8.elementsEqual(space.label.utf8), space.label != space.workspaceID,
                  !space.title.isEmpty || !space.name.isEmpty,
                  !space.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !space.label.unicodeScalars.contains(where: {
                      $0.properties.generalCategory == .control || $0.properties.isBidiControl
                  }) else { return nil }
            return space.label
        }
    }
}

@MainActor @Observable
final class PhoneUsageLoader {
    struct Request: Equatable {
        let recordID: String
        /// No token period on Home. It only needs account limits.
        let period: PhoneUsagePeriod?
        var connectionID: ObjectIdentifier?
        var refresh: UUID?
        var identity: PhoneModelSpendSource.ID?
    }

    private(set) var request: Request?
    private(set) var report: PhoneUsageReport?
    @ObservationIgnored private var current: UUID?
    private static let log = Logger(subsystem: "com.marclamy.bastion", category: "phone-usage")

    func load(_ next: Request?, source: PhoneUsageSource?, timeZone: TimeZone = .current) async {
        guard !Task.isCancelled else { return }
        // A quick switch back to the same Mac can have the same request as the first visit.
        let attempt = UUID()
        current = attempt
        request = next
        report = nil
        guard let next, let source, next.connectionID == source.connectionID else { return }
        func currentHost() -> Bool {
            guard let identity = next.identity else { return true }
            guard identity.machine.recordID == next.recordID, identity.machine.connection == source.connectionID else { return false }
            if next.period == nil {
                return identity == source.homeLimits?.id && source.homeLimits?.current() == true
            }
            return identity == source.models?.id && source.models?.current() == true
        }
        guard currentHost() else { return }
        let range = PhoneUsageRange(next.period ?? .today, now: source.now, timeZone: timeZone)
        var result = PhoneUsageReport()
        result.limitOwners = source.organizations
        result.limitSource = next.period == nil ? next.identity : source.models?.id
        if next.period != nil {
            // At midnight the token interval may be empty. Limits still have a full week.
            result.historyRevision = attempt
        }
        // Capture the same interval and account identities before either read.
        // Opening a disclosure later must not move the report's upper bound.
        if let models = source.models, let period = next.period, models.id.machine.recordID == next.recordID,
           models.id.machine.connection == source.connectionID, range.tokensFromMs < range.toMs {
            let request = PhoneModelSpendSource.Request(attempt: attempt, id: models.id, period: period,
                                                        range: range, zone: timeZone)
            result.models = request
            result.daily = source.daily?.target(request, timeZone: timeZone)
            result.turns = source.turns
        }
        do {
            let history = try await source.limits(range)
            guard !Task.isCancelled, current == attempt else { return }
            result.read(history, now: source.now, range: range)
        } catch {
            guard !Task.isCancelled, current == attempt else { return }
            Self.log.error("limit_history failed: \(String(describing: error), privacy: .private)")
            result.limitsError = PhoneCreateError.of(error).message
        }
        guard currentHost() else { return }
        guard next.period != nil else {
            report = result
            return
        }
        do {
            result.read(try await source.tokens(range), workspaces: source.workspaces)
        } catch {
            Self.log.error("usage_query failed: \(String(describing: error), privacy: .private)")
            result.tokensError = PhoneCreateError.of(error).message
        }
        guard !Task.isCancelled, current == attempt, currentHost() else { return }
        report = result
    }
}
