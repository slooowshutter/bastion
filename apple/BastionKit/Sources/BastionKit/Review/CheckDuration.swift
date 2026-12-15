import Foundation

extension BNGitState {
    /// Check timings travel in the same snapshot and order as the visible checks.
    public func checkDuration(at index: Int, now: Date) -> String? {
        guard hasPullRequest, pullRequest.number > 0, prError.isEmpty,
              checkTimings.count == pullRequest.checks.count, checkTimings.indices.contains(index)
        else { return nil }

        let timing = checkTimings[index]
        guard let start = Self.checkDate(timing.startedAt) else { return nil }
        let end: Date
        switch pullRequest.checks[index].state {
        case .pending where timing.completedAt.isEmpty:
            end = now
        case .passed, .failed:
            guard let completion = Self.checkDate(timing.completedAt) else { return nil }
            end = completion
        default:
            return nil
        }
        guard start <= end, end <= now,
              let ms = UInt64(exactly: (end.timeIntervalSince(start) * 1000).rounded(.down))
        else { return nil }
        return ChatRows.duration(ms)
    }

    private static func checkDate(_ value: String) -> Date? {
        guard let match = value.wholeMatch(of: /([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]+)?Z/),
              !value.hasPrefix("0000"), !value.hasPrefix("0001") else { return nil }
        // Reject calendar overflow even if Foundation normalizes it to the next day.
        let whole = String(match.1) + "Z"
        guard let date = ISO8601DateFormatter().date(from: whole), date.ISO8601Format() == whole else { return nil }
        guard let fraction = match.2 else { return date }
        guard let interval = Double(fraction), interval < 1 else { return nil }
        return date.addingTimeInterval(interval)
    }
}
