import BastionKit
import Foundation

#if DEBUG || targetEnvironment(simulator)
/// The fixture has one completed turn with a token report, and one finished tool in that turn.
/// Date them from the chat's activity like the rest of the phone's sample, so Today can show them.
struct FixtureUsage: Sendable {
    private let chat: BNChat
    private let organizationID: String
    private let turn: BNAgentEvent
    private let amounts: BNModelUsage
    private let tool: BNItem
    private let toolDuration: UInt64

    init?(_ content: FixtureContent.Made) {
        guard let chat = content.snapshot.chats.first(where: { $0.chatID == PhoneChatSample.tabs.first?.id }),
            let workspace = content.snapshot.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
            let project = content.snapshot.projects.first(where: { $0.projectID == workspace.projectID }),
            let events = content.stored[chat.chatID],
            let usage = events.first(where: { !$0.usageUpdated.turn.isEmpty }), let amounts = usage.usageUpdated.turn.first,
            let turn = events.first(where: {
                if case .turnCompleted? = $0.body { return $0.turnID == usage.turnID }
                return false
            }),
            let end = events.first(where: {
                $0.turnID == turn.turnID && $0.itemCompleted.item.kind == .toolCall && $0.itemCompleted.item.status == .completed
            }),
            let start = events.first(where: { $0.itemID == end.itemID && $0.itemCompleted.item.status == .running }),
            end.tsMs >= start.tsMs
        else { return nil }
        self.chat = chat
        organizationID = project.organizationID
        self.turn = turn
        self.amounts = amounts
        tool = end.itemCompleted.item
        toolDuration = end.tsMs - start.tsMs
    }

    /// The two readings of Claude account b from testing-ui/app/phone/data.ts.
    /// One sample per native window, so bucketing leaves both intact.
    func limits(_ query: BNLimitHistory) -> BNLimitSamples {
        var result = BNLimitSamples()
        guard query.fromMs <= chat.activeMs, chat.activeMs < query.toMs,
            query.account.isEmpty || query.account == chat.account else { return result }
        let date = Date(timeIntervalSince1970: Double(chat.activeMs) / 1000)
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        func sample(_ window: String, _ standard: String, _ used: Double, reset: Date?) -> BNLimitSample {
            var sample = BNLimitSample()
            sample.tsMs = chat.activeMs
            sample.agent = AgentKinds.claude.id
            sample.account = chat.account
            sample.window = window
            sample.standardWindow = standard
            sample.usedPercent = used
            if let reset { sample.resetsAtMs = UInt64(reset.timeIntervalSince1970 * 1000) }
            sample.status = "allowed"
            sample.source = "event"
            sample.trigger = "turn_end"
            sample.chatID = chat.chatID
            sample.turnID = turn.turnID
            return sample
        }
        result.samples = [
            sample("five_hour", "session", 21, reset: calendar.date(byAdding: .hour, value: 5, to: date)),
            sample("seven_day", "weekly_all", 38, reset: calendar.date(byAdding: .weekOfYear, value: 1, to: date)),
        ]
        return result
    }

    func report(_ query: BNUsageQuery) -> Result<BNUsageReport, FixtureRefusal> {
        let keys = query.groupBy + query.filter.map(\.key)
        let tools = keys.contains(.tool) || keys.contains(.source)
        let date = Date(timeIntervalSince1970: Double(chat.activeMs) / 1000 + Double(query.utcOffsetMinutes) * 60)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.timeZone = .gmt
        func format(_ pattern: String) -> String {
            formatter.dateFormat = pattern
            return formatter.string(from: date)
        }
        var values: [BNUsageKey: String] = [
            .day: format("yyyy-MM-dd"), .dayHour: format("yyyy-MM-dd HH"), .hour: format("HH"), .weekday: format("e"),
            .workspace: chat.workspaceID, .chat: chat.chatID,
        ]
        var row = BNUsageRow()
        if tools {
            values[.tool] = tool.name
            values[.source] = "builtin"
            row.calls = 1
            row.durationMs = toolDuration
            row.outputBytes = UInt64(tool.output.utf8.count)
        } else {
            values[.agent] = chat.agent
            values[.account] = chat.account
            values[.organization] = organizationID
            values[.model] = amounts.model
            values[.turn] = chat.chatID + "/" + turn.turnID
            row.turns = 1
            row.durationMs = turn.turnCompleted.durationMs
            // No value in the conversation means unreported, not zero.
            if amounts.hasInputNew { row.inputNew = sum(amounts.inputNew) }
            if amounts.hasOutput { row.output = sum(amounts.output) }
            if amounts.hasCacheRead { row.cacheRead = sum(amounts.cacheRead) }
            if amounts.hasCacheWrite { row.cacheWrite = sum(amounts.cacheWrite) }
            if amounts.hasReasoning { row.reasoning = sum(amounts.reasoning) }
            if amounts.hasCostReportedUsd { row.costReportedUsd = amounts.costReportedUsd }
            if query.groupBy.contains(.turn) {
                row.tsMs = chat.activeMs
                row.chatID = chat.chatID
                row.turnID = turn.turnID
            }
        }
        guard keys.allSatisfy({ values[$0] != nil }) else {
            return .failure(FixtureRefusal(code: .invalidArgument, message: "Unsupported or mixed usage keys."))
        }
        var result = BNUsageReport()
        if query.fromMs <= chat.activeMs, chat.activeMs < query.toMs,
            query.filter.allSatisfy({ filter in values[filter.key].map { filter.values.contains($0) } == true }) {
            row.keys = query.groupBy.compactMap { values[$0] }
            result.rows = [row]
        }
        return .success(result)
    }

    private func sum(_ value: UInt64) -> BNUsageSum {
        var sum = BNUsageSum()
        sum.value = value
        sum.reported = 1
        return sum
    }
}
#endif
