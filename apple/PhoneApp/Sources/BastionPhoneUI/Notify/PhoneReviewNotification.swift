import BastionKit
import Foundation

typealias PhoneReviewNotification = ReviewTransition

extension ReviewTransition {
    fileprivate var notification: PhoneLocalNotification {
        let id = "review:\(ready ? "ready" : "merged"):\(workspaceID)"
        return PhoneLocalNotification(identifier: id, threadID: id, title: "Bastion",
                                      body: message,
                                      category: nil, userInfo: [:])
    }
}

/// A permission prompt can outlive a review, a preference or a connection.
/// Forget the pending ID at the first mismatch, even if the same state returns.
@MainActor
struct PhoneReviewNotifications {
    private struct Stream {
        let link: PhoneMachineLink.ID
        let settings: BNReviewAlerts
        let seq: UInt64
        let rows: [String: PhoneReviewNotification]
        var pending: [String: UUID] = [:]
    }

    fileprivate struct Gap: Hashable {
        let pair: PhoneAlertPreferences.Pair
        let identifier: String
    }

    struct Event {
        fileprivate let id = UUID()
        fileprivate let recordID: String
        fileprivate let row: PhoneReviewNotification
        fileprivate let gap: Gap
        let notification: PhoneLocalNotification
    }

    private var streams: [String: Stream] = [:]
    private var last: [Gap: (id: UUID, at: Date)] = [:]
    private var catchingUp: Set<String> = []
    private var ambiguous: [String: [String: UInt64]] = [:]

    mutating func reset(_ recordID: String, progress: [BNWorkspaceProgress]?) {
        streams[recordID] = nil
        ambiguous[recordID] = nil
        guard let progress else {
            catchingUp.insert(recordID)
            return
        }
        catchingUp.remove(recordID)
        // WorkStore keeps the last row for a duplicate ID. It cannot prove a transition.
        let duplicates = Dictionary(grouping: progress, by: \.workspaceID).compactMapValues {
            $0.count > 1 ? $0.last?.updatedMs : nil
        }
        if !duplicates.isEmpty { ambiguous[recordID] = duplicates }
    }

    mutating func step(_ model: PhoneModel, alerts: PhoneAlertPreferences, at: Date) -> [Event] {
        last = last.filter { at.timeIntervalSince($0.value.at) < Limits.notifyMinGap }
        var events: [Event] = []
        var next: [String: Stream] = [:]
        if model.presence.active {
            for host in model.hosts where !catchingUp.contains(host.id) {
                guard let link = alerts.target(host.id), let pair = PhoneAlertPreferences.Pair(host.record),
                      let settings = alerts.reviews.confirmed(link), settings.readyToMerge || settings.merged else { continue }
                let old = streams[host.id]
                let continuous = old?.link == link && old?.settings == settings
                let seq = host.host.seq
                if continuous, old?.seq == seq {
                    next[host.id] = old
                    continue
                }
                var rows = PhoneReviewNotification.read(host.work)
                if let blocked = ambiguous[host.id] {
                    for (id, updated) in blocked where rows[id]?.updated == updated { rows[id] = nil }
                }
                var stream = Stream(link: link, settings: settings, seq: seq, rows: rows)
                if continuous, let old, seq > old.seq, seq - old.seq == 1 {
                    for (id, row) in stream.rows {
                        guard let before = old.rows[id] else { continue }
                        if row == before {
                            stream.pending[id] = old.pending[id]
                        } else if row.follows(before, settings: settings) {
                            let notification = row.notification
                            let gap = Gap(pair: pair, identifier: notification.identifier)
                            guard last[gap] == nil else { continue }
                            let event = Event(recordID: host.id, row: row, gap: gap, notification: notification)
                            stream.pending[id] = event.id
                            events.append(event)
                        }
                    }
                }
                next[host.id] = stream
            }
        }
        streams = next
        return events
    }

    func current(_ event: Event, model: PhoneModel, alerts: PhoneAlertPreferences) -> Bool {
        guard model.presence.active, let stream = streams[event.recordID],
              stream.pending[event.row.workspaceID] == event.id,
              alerts.target(event.recordID) == stream.link, alerts.reviews.confirmed(stream.link) == stream.settings,
              let host = model.hosts.first(where: { $0.id == event.recordID }), host.host.seq == stream.seq,
              PhoneAlertPreferences.Pair(host.record) == event.gap.pair else { return false }
        return PhoneReviewNotification.read(host.work)[event.row.workspaceID] == event.row
    }

    mutating func reserve(_ event: Event, at: Date) -> Bool {
        if let prior = last[event.gap], at.timeIntervalSince(prior.at) < Limits.notifyMinGap { return false }
        last[event.gap] = (event.id, at)
        return true
    }

    mutating func finish(_ event: Event, shown: Bool) {
        if streams[event.recordID]?.pending[event.row.workspaceID] == event.id {
            streams[event.recordID]?.pending[event.row.workspaceID] = nil
        }
        if !shown, last[event.gap]?.id == event.id { last[event.gap] = nil }
    }
}
