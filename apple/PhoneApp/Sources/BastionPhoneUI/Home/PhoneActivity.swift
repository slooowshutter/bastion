import BastionKit
import Foundation

/// A chat has one active_ms. It can contribute to one hour, however many
/// times the Mac has reported it. The workspace on that update is its route.
struct PhoneActivity {
    struct Update: Identifiable {
        let row: PhoneDrawerRow
        let chat: PhoneDrawerChat
        // Keep the Mac timestamp on the chat used to revalidate a tap.
        let localMs: UInt64
        var id: PhoneChatRef { PhoneChatRef(recordID: row.recordID, chatID: chat.id) }

        func time(in zone: TimeZone) -> String {
            var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute().timeZone(.specificName(.short))
            style.timeZone = zone
            return Date(timeIntervalSince1970: Double(localMs) / 1000).formatted(style)
        }
    }

    struct Hour: Identifiable {
        /// Zero is the most recent hour, including now.
        let id: Int
        var updates: [Update] = []
        var label: String { id == 0 ? "Last hour" : "\(id) to \(id + 1) hours ago" }
        var summary: String { "\(label), " + (updates.count == 1 ? "1 chat" : "\(updates.count) chats") }
    }

    static let hourMs = HourlyToolActivity.hourMs
    static let hourCount = HourlyToolActivity.hourCount
    let hours: [Hour]
    let count: Int
    let stale: Bool
    let invalidTimes: Bool

    init(home: PhoneHomeValues, now: Date, clocks: [String: PhoneModel.HostClock] = [:]) {
        stale = home.waiting?.stale == true || home.machines.contains { $0.link != .connected }
        let end = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)) ?? 0
        // Use elapsed hours, even on a day when the local clock changes.
        var buckets = (0..<Self.hourCount).map { Hour(id: $0) }
        var latest: [PhoneChatRef: Update] = [:]
        var invalid = false
        for row in home.rows where !row.recordID.isEmpty && !row.workspace.id.isEmpty {
            for chat in row.chats where !chat.id.isEmpty {
                guard let localMs = row.activityMs(chat, clocks: clocks, through: end) else {
                    invalid = true
                    continue
                }
                guard (end - localMs) / Self.hourMs < buckets.count else { continue }
                let update = Update(row: row, chat: chat, localMs: localMs)
                if localMs > (latest[update.id]?.localMs ?? 0) { latest[update.id] = update }
            }
        }
        invalidTimes = invalid
        count = latest.count
        for update in latest.values {
            let age = Int((end - update.localMs) / Self.hourMs)
            buckets[age].updates.append(update)
        }
        for index in buckets.indices {
            buckets[index].updates.sort { a, b in
                if a.localMs != b.localMs { return a.localMs > b.localMs }
                return (a.row.recordID, a.chat.id) < (b.row.recordID, b.chat.id)
            }
        }
        hours = buckets
    }
}
