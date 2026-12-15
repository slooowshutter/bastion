import BastionKit

/// The history is already newest first, including across replayed pages.
struct PhoneToolActivitySummary {
    let total: Int
    let latest: LoadedToolActivity?
    private(set) var running = 0
    private(set) var pending = 0

    init(_ calls: [LoadedToolCall]) {
        total = calls.count
        latest = calls.first.map(LoadedToolActivity.init)
        for call in calls where call.line.status == .running {
            let activity = LoadedToolActivity(call)
            if activity.running { running += 1 }
            if activity.pending { pending += 1 }
        }
    }

    var heading: String {
        var words: [String] = []
        if running > 0 { words.append("\(running) running") }
        if pending > 0 { words.append("\(pending) pending") }
        words.append("Loaded history only, newest first")
        return words.joined(separator: " · ")
    }

    var summary: String {
        guard let latest else { return "" }
        let word = running == 0 && latest.status != .done ? latest.label : latest.summary(running: running)
        guard pending > 0 else { return word }
        if running == 0 && latest.pending { return pending == 1 ? word : "\(pending) pending" }
        return "\(word) · \(pending) pending"
    }

    func spoken(_ category: String) -> String {
        let detail = running == 1 ? "1 running" + (pending > 0 ? ", \(pending) pending" : "") : summary
        return "\(category), \(total) \(total == 1 ? "call" : "calls"), \(detail)"
    }
}
