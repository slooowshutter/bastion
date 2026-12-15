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
    private(set) var completed = 0
    private(set) var waiting = 0
    private(set) var failed = 0

    init(home: PhoneHomeValues, now: Date, clocks: [String: PhoneModel.HostClock] = [:]) {
        let offline = Set(home.machines.lazy.filter { $0.link != .connected }.map(\.recordID))
        stale = home.waiting?.stale == true || !offline.isEmpty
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
        let span = UInt64(Self.hourCount) * Self.hourMs
        let start = end > span ? end - span : 0
        for update in latest.values {
            let age = Int((end - update.localMs) / Self.hourMs)
            buckets[age].updates.append(update)
            let row = update.row, chat = update.chat
            guard row.fromSyncedHost, !offline.contains(row.recordID),
                  home.syncedRecordIDs?.contains(row.recordID) != false, chat.failureSetAside != true else { continue }
            switch chat.displayState {
            case .needsYou: waiting += 1
            case .failed: failed += 1
            case .working: break
            case .idle, .unread:
                // A later update can bring an old result into view. The gap
                // between the two Mac timestamps is independent of clock skew.
                guard let turn = chat.outcome, turn.status == .completed,
                      turn.completedMs > 0, turn.completedMs <= chat.activeMs,
                      chat.activeMs - turn.completedMs < update.localMs - start else { continue }
                completed += 1
            }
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
