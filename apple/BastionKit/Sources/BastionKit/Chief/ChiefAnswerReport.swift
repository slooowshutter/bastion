import Foundation

/// A single Mac's answers from local midnight through an explicit check.
public struct ChiefAnswerReport: Sendable, Equatable {
    public struct Window: Sendable, Equatable {
        public let request: BNReadChiefAnswers
        public let checkedAt: Date
        private let day: DateInterval
        private let calendarID: Calendar.Identifier
        private let zone: String
        fileprivate let offset: TimeInterval

        public init?(now: Date, calendar: Calendar, offset: TimeInterval) {
            guard Connection.validHostClockOffset(offset), now.timeIntervalSince1970 > 0, now < .distantFuture,
                  let day = calendar.dateInterval(of: .day, for: now),
                  day.start <= now, now < day.end, day.duration <= Limits.chiefAnswerWindow else { return nil }

            // Compare in local time so a fractional offset can't admit yesterday's final
            // millisecond or lose an answer stamped at the exact instant of the tap.
            func bound(_ date: Date, through: Bool) -> UInt64? {
                let ms = (date.timeIntervalSince1970 + offset) * 1_000
                guard let nearest = UInt64(exactly: ms.rounded()), BranchHistory.validTime(nearest) else { return nil }
                let local = Self.localDate(nearest, offset: offset)
                return local < date || (through && local == date) ? nearest + 1 : nearest
            }
            guard let from = bound(day.start, through: false), let to = bound(now, through: true),
                  from < to, to - from <= UInt64(Limits.chiefAnswerWindow * 1_000) else { return nil }
            request = .with {
                $0.fromMs = from
                $0.toMs = to
            }
            checkedAt = now
            self.day = day
            calendarID = calendar.identifier
            zone = calendar.timeZone.identifier
            self.offset = offset
        }

        public func isCurrent(now: Date, calendar: Calendar, offset: TimeInterval) -> Bool {
            now >= checkedAt && now < day.end && self.offset == offset
                && calendar.identifier == calendarID && calendar.timeZone.identifier == zone
                && calendar.dateInterval(of: .day, for: now) == day
        }

        fileprivate static func localDate(_ ms: UInt64, offset: TimeInterval) -> Date {
            Date(timeIntervalSince1970: Double(ms) / 1_000 - offset)
        }
    }

    public let window: Window
    public let reply: BNChiefAnswers

    init?(_ reply: BNChiefAnswers, window: Window) {
        guard reply.unknownFields.data.isEmpty, reply.hasTarget, reply.target.unknownFields.data.isEmpty,
              reply.target == window.request, reply.receipts.count <= Limits.chiefAnswersMax,
              !reply.cut || reply.receipts.count == Limits.chiefAnswersMax else { return nil }
        var seen = Set<String>()
        var latest = window.request.toMs - 1
        for receipt in reply.receipts {
            guard receipt.unknownFields.data.isEmpty, BastionID.isValid(receipt.itemID),
                  seen.insert(receipt.itemID).inserted, receipt.answeredMs >= window.request.fromMs,
                  receipt.answeredMs <= latest else { return nil }
            switch receipt.outcome {
            case .questionAnswered, .looksRight, .somethingWrong, .works, .doesNotWork: break
            default: return nil
            }
            // The host orders ties by creation time and row ID. Neither is sent to the client.
            latest = receipt.answeredMs
        }
        self.window = window
        self.reply = reply
    }

    public func answerDate(_ receipt: BNChiefReceipt) -> Date {
        Window.localDate(receipt.answeredMs, offset: window.offset)
    }
}
