import BastionKit

/// Count only the rows on screen. The separate daily workspace totals
/// include turns for deleted chats that have no matching Feed row.
enum FeedHeadingFacts {
    private static func turns(_ count: Int) -> String {
        "\(count) \(count == 1 ? "turn" : "turns") shown"
    }

    static func day(_ day: WorkspaceFeed.Day) -> String? {
        guard day.id != nil else { return nil }
        let count = day.events.count { $0.turn != nil }
        return count == 0 ? nil : turns(count)
    }

    static func group(_ group: WorkspaceFeed.Group) -> String? {
        let events = group.days.lazy.filter { $0.id != nil }.flatMap(\.events)
        guard let chat = group.id else {
            let count = events.count(where: \.commit)
            return count == 0 ? nil : "\(count) \(count == 1 ? "commit" : "commits") shown"
        }
        let records: [WorkspaceTurnReport.Record] = events.compactMap {
            $0.turn?.chatID == chat ? $0.turn : nil
        }
        guard !records.isEmpty else { return nil }
        var facts = [turns(records.count)]
        let durations = records.map(\.durationMs)
        if let ms = UsageRowValue.sum(durations) {
            let span = ChatRows.duration(ms)
            let duration = span == ChatRows.duration(0) ? "\(ms) ms" : span
            facts.append("Agent time " + duration + (durations.contains(nil) ? " (partial)" : ""))
        } else {
            facts.append("Time not reported")
        }
        let prices = records.compactMap(\.costUSD)
        if prices.isEmpty {
            facts.append("Cost not reported")
        } else {
            let cost = WorkspaceSpend.dollars(prices.reduce(0, +))
            facts.append("Cost " + cost + (prices.count == records.count ? "" : " (partial)"))
        }
        return facts.joined(separator: " · ")
    }
}
