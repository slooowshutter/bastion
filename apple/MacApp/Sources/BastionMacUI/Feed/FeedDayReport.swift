import BastionKit
import Foundation

/// The story follows the visible rows. Workspace figures also include deleted chats.
struct FeedDayReport {
    let date: String?
    let story: String?
    let heading: String

    init(day: WorkspaceFeed.Day, calendar: Calendar, history: BranchHistory?) {
        let count = day.events.count
        heading = "What happened · \(count) \(count == 1 ? "row" : "rows") shown"
        date = day.id.map {
            $0.formatted(Date.FormatStyle(date: .complete, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
        }
        story = Self.story(day: day, calendar: calendar, history: history)
    }

    private static func story(day: WorkspaceFeed.Day, calendar: Calendar, history: BranchHistory?) -> String? {
        guard let start = day.id, let interval = calendar.dateInterval(of: .day, for: start) else { return nil }
        var rows = Set<String>()
        var starts = 0, answers = 0, checks = 0, pushes = 0, opened = 0, changesOfStage = 0
        var turns = Set<Int>()
        var chats = Set<String>()
        var commits = [BNBranchCommit]()
        for event in day.events where !event.pending && event.request == nil {
            guard let time = event.date, time >= interval.start, time < interval.end,
                  rows.insert(event.id).inserted else { return nil }
            switch event.fact {
            case .chatStart: starts += 1
            case .answeredTest: answers += 1
            case .ambiguous: return nil
            case .observed(let kind):
                switch kind {
                case .stageChanged: changesOfStage += 1
                case .pushed: pushes += 1
                case .openedRequest: opened += 1
                case .checkPassed: checks += 1
                case .unspecified, .UNRECOGNIZED: return nil
                }
            case .commit:
                guard let record = event.checkedCommit(in: history) else { return nil }
                commits.append(record)
            case nil:
                guard let turn = event.turn else { continue }
                guard event.chatID == turn.chatID, event.ms == turn.endMs, turns.insert(turn.id).inserted else { return nil }
                chats.insert(turn.chatID)
            }
        }

        var sentences = [String]()
        if starts > 0 {
            sentences.append("\(starts) \(starts == 1 ? "chat" : "chats") started.")
        }
        if !turns.isEmpty {
            let subject = "\(turns.count) recorded \(turns.count == 1 ? "turn" : "turns")"
            sentences.append("\(subject) ended in \(chats.count) \(chats.count == 1 ? "chat" : "chats").")
        }
        if !commits.isEmpty {
            sentences.append(history?.cut == false ? changes(commits) : "Only part of the branch history is available.")
        }
        if answers > 0 {
            sentences.append("\(answers) \(answers == 1 ? "test received an answer" : "tests received answers").")
        }
        var observed = [String]()
        if changesOfStage > 0 { observed.append("\(changesOfStage) stage \(changesOfStage == 1 ? "change" : "changes")") }
        if pushes > 0 { observed.append("\(pushes) \(pushes == 1 ? "push" : "pushes")") }
        if opened > 0 { observed.append("\(opened) new \(opened == 1 ? "request" : "requests")") }
        if checks > 0 { observed.append("\(checks) successful local \(checks == 1 ? "check" : "checks")") }
        if !observed.isEmpty {
            sentences.append("The Mac reported \(observed.formatted(.list(type: .and))).")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    private static func changes(_ commits: [BNBranchCommit]) -> String {
        let subject = "\(commits.count) \(commits.count == 1 ? "commit" : "commits") on the checked branch"
        guard let added = UsageRowValue.sum(commits.map { $0.linesAdded }),
              let removed = UsageRowValue.sum(commits.map { $0.linesRemoved }) else {
            return "The report shows \(subject)."
        }
        return "\(subject) added \(added) \(added == 1 ? "line" : "lines") and removed \(removed)."
    }
}
