import BastionKit
import Foundation

/// A chat has one active_ms. It can contribute to one hour, however many
/// times the Mac has reported it. The workspace on that update is its route.
struct PhoneActivity {
    enum Status: String, CaseIterable {
        case completed = "Completed", waiting = "Waiting", failed = "Failed"
    }

    struct Update: Identifiable {
        let row: PhoneDrawerRow
        let chat: PhoneDrawerChat
        // Keep the Mac timestamp on the chat used to revalidate a tap.
        let localMs: UInt64
        fileprivate(set) var status: Status?
        var id: PhoneChatRef { PhoneChatRef(recordID: row.recordID, chatID: chat.id) }

        fileprivate func latestState(since start: UInt64, offline: Set<String>, synced: Set<String>?) -> Status? {
            guard row.fromSyncedHost, !offline.contains(row.recordID),
                  synced?.contains(row.recordID) != false, chat.failureSetAside != true else { return nil }
            switch chat.displayState {
            case .needsYou: return .waiting
            case .failed: return .failed
            case .working: return nil
            case .idle, .unread:
                // A later update can bring an old result into view. The gap
                // between the two Mac timestamps is independent of clock skew.
                guard let turn = chat.outcome, turn.status == .completed,
                      turn.completedMs > 0, turn.completedMs <= chat.activeMs,
                      chat.activeMs - turn.completedMs < localMs - start else { return nil }
                return .completed
            }
        }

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
    private var totals: [Status: Int] = [:]
    var completed: Int { total(.completed) }
    var waiting: Int { total(.waiting) }
    var failed: Int { total(.failed) }

    func total(_ status: Status?) -> Int {
        status.map { totals[$0, default: 0] } ?? count
    }

    func choices(including selected: Status?) -> [Status] {
        Status.allCases.filter { $0 == selected || total($0) > 0 }
    }

    func hours(matching status: Status?) -> [Hour] {
        guard let status else { return hours }
        return hours.map { Hour(id: $0.id, updates: $0.updates.filter { $0.status == status }) }
    }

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
        for var update in latest.values {
            let age = Int((end - update.localMs) / Self.hourMs)
            update.status = update.latestState(since: start, offline: offline, synced: home.syncedRecordIDs)
            if let status = update.status { totals[status, default: 0] += 1 }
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
