import BastionKit

extension WorkspaceTurnReport.Record {
    @MainActor var feedMeasurements: String {
        var detail = ["Recorded turn"]
        if let time = durationMs {
            let span = ChatRows.duration(time)
            detail.append(span == ChatRows.duration(0) ? "\(time) ms" : span)
        }
        if let tokens {
            detail.append("\(UsageBoard.tokensText(tokens)) tokens" + (partialTokens ? " (partial)" : ""))
        }
        if detail.count == 1 && costUSD == nil { detail.append("Usage amounts unavailable") }
        return detail.joined(separator: " · ")
    }
}

extension WorkspaceFeed {
    /// A position belongs to just this report. Never label a historical record
    /// with the current model, approval, or outcome of its chat.
    @MainActor func recording(_ report: WorkspaceTurnReport, verifiedHost: String) -> Self {
        guard report.hostID.utf8.elementsEqual(verifiedHost.utf8),
              report.workspaceID == key.workspaceID, report.fromMs == createdMs,
              !history.contains(where: { $0.id.hasPrefix("recorded/") }) else { return self }
        let starts = Dictionary(grouping: history.filter { $0.id.hasPrefix("start/") }, by: \.chatID)
        var events: [Event] = []
        var endings = [String: Set<UInt64>]()
        for record in report.records {
            guard let matches = starts[record.chatID], matches.count == 1, let chat = matches.first,
                  chat.ms >= createdMs, chat.ms <= record.endMs else { continue }
            let agent = chat.agent.flatMap {
                $0.hostID == key.hostID && $0.workspaceID == key.workspaceID && $0.id == record.chatID ? $0 : nil
            }
            let detail = [record.feedMeasurements, record.costUSD.map(WorkspaceSpend.dollars)].compactMap { $0 }
            events.append(Event(id: "recorded/\(record.id)", ms: record.endMs, filter: .agents, symbol: "chart.bar",
                                title: chat.title, detail: detail.joined(separator: " · "), agent: agent, chatID: record.chatID, turn: record))
            endings[record.chatID, default: []].insert(record.endMs)
        }
        guard !events.isEmpty else { return self }
        var result = self
        result.history.removeAll { event in
            guard let chat = event.chatID, event.id == "activity/" + chat else { return false }
            return endings[chat]?.contains(event.ms) == true
        }
        result.history.append(contentsOf: events)
        result.history.sort { $0.ms > $1.ms }
        return result
    }
}
