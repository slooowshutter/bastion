import BastionKit
import Foundation

extension PhoneModel.HostClock {
    /// A disconnected or replaced Mac must not lend its old offset to this visit.
    @MainActor static func activityClocks(
        in hosts: [PhoneDrawerGroups],
        current: (PhoneToolActivity.Identity) -> PhoneModel.TurnClock?
    ) -> [String: Self] {
        var clocks: [String: Self] = [:]
        for (record, copies) in Dictionary(grouping: hosts, by: \.recordID) {
            guard !record.isEmpty, copies.count == 1, let source = copies.first, source.current,
                  let id = source.hostID, !id.isEmpty, let connection = source.connectionID,
                  let generation = source.recordGeneration, let epoch = source.epoch,
                  let clock = current(.init(recordID: record, hostID: id, connection: connection,
                                            generation: generation, epoch: epoch))?.host,
                  clock.recordID.utf8.elementsEqual(record.utf8) else { continue }
            clocks[record] = clock
        }
        return clocks
    }
}

extension PhoneDrawerRow {
    /// Activity stays in host time on the row used to revalidate a tap.
    func activityMs(_ chat: PhoneDrawerChat, clocks: [String: PhoneModel.HostClock], through end: UInt64) -> UInt64? {
        guard let local = localActivityMs(chat.activeMs, clocks: clocks), local <= end else { return nil }
        return local
    }

    func localActivityMs(_ raw: UInt64?, clocks: [String: PhoneModel.HostClock]) -> UInt64? {
        guard let raw, raw > 0 else { return nil }
        guard let clock = clocks[recordID], clock.recordID.utf8.elementsEqual(recordID.utf8) else {
            return raw
        }
        guard let local = UInt64(exactly: (Double(raw) - clock.offset * 1000).rounded()), local > 0 else { return nil }
        return local
    }

    func lastActivity(in dates: WorkspaceDates<Self>, clocks: [String: PhoneModel.HostClock]) -> Date? {
        // A malformed newest chat must not hide another chat's valid activity.
        chats.compactMap { chat -> Date? in
            guard !chat.id.isEmpty, chat.activeMs >= chat.createdMs,
                  chat.activeMs >= (createdMs ?? 0) else { return nil }
            return dates.reported(localActivityMs(chat.activeMs, clocks: clocks))
        }.max()
    }
}
