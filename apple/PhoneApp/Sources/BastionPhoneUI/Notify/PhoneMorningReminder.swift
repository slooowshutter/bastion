import BastionKit
import Foundation
import Observation
import os
#if os(iOS)
import UserNotifications
#endif

enum PhoneMorningNotice {
    static let id = "bastion.morning-reminder"
    static let title = "Bastion"
    static let body = "Check Home for updates."
    // No fixed time zone or date. iOS follows the phone's local clock.
    static let time = DateComponents(hour: Limits.morningBriefHour, minute: 0)

    static func local(_ identifier: String, isPush: Bool) -> Bool {
        identifier == id && !isPush
    }
}

struct PhoneMorningRequests: Equatable {
    var pending = false
    var delivered = false
    var unexpected = false
}

@MainActor protocol PhoneMorningSchedule: AnyObject {
    func permission() async -> PhoneNotificationPermission
    func morningRequests() async -> PhoneMorningRequests
    func addMorning() async throws
    func removeMorning()
}

/// The calendar request itself is the preference. A stale read or a late
/// completion can never authorize a new request.
@MainActor @Observable
final class PhoneMorningReminder {
    private(set) var enabled = false
    private(set) var busy = false
    private(set) var problem: String?
    private(set) var checkingTap = false
    private(set) var openHome = false
    private var paired = false
    private var allowed = false
    private var schedule: (any PhoneMorningSchedule)?
    @ObservationIgnored private var records: [HostRecord]?
    @ObservationIgnored private var change: Bool?
    @ObservationIgnored private var checkAgain = false

    var canChange: Bool { !busy && paired && allowed && schedule != nil }
    var canPresent: Bool { enabled && canChange && problem == nil }

    var explanation: String? {
        if schedule == nil { return "Reminders are unavailable in this preview." }
        if busy { return "Checking the reminder…" }
        if let problem { return problem }
        if !paired { return "Pair a Mac to use reminders." }
        if !allowed { return "Allow notifications for Bastion in Notifications." }
        return nil
    }

    func connect(_ schedule: any PhoneMorningSchedule, hosts: [PhoneHost]) {
        self.schedule = schedule
        follow(hosts)
    }

    func follow(_ hosts: [PhoneHost]) {
        guard schedule != nil else { return }
        let current = hosts.compactMap { host -> HostRecord? in
            switch host.state {
            case .unverified, .keyMissing, .rejected(.revoked), .rejected(.unknownDevice): return nil
            default: break
            }
            guard host.row != .unknownDevice, host.row != .revoked, host.row != .unverified, host.row != .keyMissing,
                  !host.id.isEmpty, case .webSocket = host.record.endpoint,
                  let pair = PhoneAlertPreferences.Pair(host.record),
                  hosts.count(where: { $0.id == host.id }) == 1,
                  hosts.count(where: { $0.record.firstHostID == pair.host }) == 1 else { return nil }
            return host.record
        }
        guard current != records else { return }
        records = current
        paired = current.contains { record in
            guard let hex = record.hostKey, let bytes = KeyProofs.bytes(hex: hex) else { return false }
            return KeyProofs.isValidKey(bytes)
        }
        if !paired { change = false }
        refresh()
    }

    func set(_ on: Bool) {
        guard !on || (canChange && !enabled) else { return }
        change = on
        refresh()
    }

    func tapped(isTap: Bool, matches: Bool) {
        guard isTap, matches, paired, change != false, schedule != nil else { return }
        checkingTap = true
        refresh()
    }

    /// Only the automatic launch may move. A chat that is already open
    /// could hold a draft or an approval, even when it looks idle.
    func takeHome(_ opening: inout PhoneOpening) {
        defer { openHome = false }
        if openHome && canPresent { opening.cancel() }
    }

    func refresh() {
        guard let schedule else { return }
        if busy { checkAgain = true; return }
        busy = true
        Task { await reconcile(schedule) }
    }

    // A single writer drains changes. In particular an opt-out while add()
    // is suspended must run after that add and its readback.
    private func reconcile(_ schedule: any PhoneMorningSchedule) async {
        var added = false
        var failure: String?
        while true {
            checkAgain = false
            var requests = await schedule.morningRequests()
            let permitted = await schedule.permission() == .allowed
            if !paired || !permitted { change = false }
            if checkAgain { continue }
            if requests.unexpected {
                failure = "The saved reminder didn’t match the daily schedule."
                change = false
            }
            if change == false || (change == nil && !requests.pending && requests.delivered) {
                added = false
                if requests != PhoneMorningRequests() {
                    schedule.removeMorning()
                    requests = await schedule.morningRequests()
                    if checkAgain { continue }
                    if requests != PhoneMorningRequests() {
                        failure = "Couldn’t remove the reminder. Check Notifications."
                    }
                }
                change = requests == PhoneMorningRequests() ? nil : false
            } else if change == true {
                change = nil
                if !requests.pending {
                    do {
                        try await schedule.addMorning()
                        added = true
                    } catch {
                        notifyLog.error("Couldn’t schedule the morning reminder: \(String(describing: error), privacy: .private)")
                        failure = "Couldn’t schedule the reminder. Try again."
                    }
                    continue
                }
            }
            allowed = permitted
            enabled = paired && permitted && requests.pending && !requests.unexpected
            if added && !enabled && failure == nil && paired && permitted {
                failure = "iOS didn’t confirm the reminder. Try again."
            }
            problem = failure
            openHome = enabled && failure == nil && (checkingTap || openHome)
            checkingTap = false
            busy = false
            return
        }
    }
}

#if os(iOS)
extension PhoneMorningNotice {
    static func matches(_ request: UNNotificationRequest) -> Bool {
        guard request.identifier == id, let trigger = request.trigger as? UNCalendarNotificationTrigger,
              trigger.repeats, trigger.dateComponents == time else { return false }
        let content = request.content
        return content.title == title && content.body == body && content.subtitle.isEmpty
            && content.sound == nil && content.badge == nil && content.categoryIdentifier.isEmpty
            && content.userInfo.isEmpty && content.threadIdentifier.isEmpty && content.attachments.isEmpty
            && content.targetContentIdentifier == nil && content.launchImageName.isEmpty
    }
}

extension SystemPhoneNotificationCenter: PhoneMorningSchedule {
    func morningRequests() async -> PhoneMorningRequests {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().filter { $0.identifier == PhoneMorningNotice.id }
        let delivered = await center.deliveredNotifications().map(\.request).filter {
            $0.identifier == PhoneMorningNotice.id && !($0.trigger is UNPushNotificationTrigger)
        }
        return PhoneMorningRequests(
            pending: !pending.isEmpty, delivered: !delivered.isEmpty,
            unexpected: pending.count > 1 || !(pending + delivered).allSatisfy(PhoneMorningNotice.matches))
    }

    func addMorning() async throws {
        let content = UNMutableNotificationContent()
        content.title = PhoneMorningNotice.title
        content.body = PhoneMorningNotice.body
        let trigger = UNCalendarNotificationTrigger(dateMatching: PhoneMorningNotice.time, repeats: true)
        try await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: PhoneMorningNotice.id, content: content, trigger: trigger))
    }

    func removeMorning() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [PhoneMorningNotice.id])
        center.removeDeliveredNotifications(withIdentifiers: [PhoneMorningNotice.id])
    }
}
#endif
