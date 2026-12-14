import BastionKit
import Foundation

/// A pending launch belongs to the pairing present when the records were loaded.
/// A later reset, re-pairing or workspace creation must never revive a discarded launch.
struct PhoneOpening {
    static let homeKey = "phone.opensOnHome"

    enum Decision: Equatable {
        case home
        case restore(PhoneLiveRoute)
    }

    private struct Target {
        let recordID: String
        let hostID: String
        let deviceID: String
        let workspaceID: String
    }

    private var started = false
    private var target: Target?
    var pending: Bool { target != nil }
    var pendingRecord: String? { target?.recordID }

    mutating func begin(home: Bool, saved: String, hosts: [PhoneHost]) {
        guard !started else { return }
        started = true
        guard !home else { return }
        let parts = saved.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
              let host = Self.unique(parts[0], in: hosts), let hostID = host.record.firstHostID else { return }
        target = Target(recordID: host.id, hostID: hostID, deviceID: host.record.deviceID, workspaceID: parts[1])
    }

    mutating func cancel() {
        started = true
        target = nil
    }

    /// Nil waits for the initial connection and host reset. An actual failure settles on Home.
    func decision(_ hosts: [PhoneHost], onHome: Bool = true, sheet: Bool = false,
                  drafting: Bool = false, notification: Bool = false) -> Decision? {
        guard let target else { return nil }
        guard onHome, !sheet, !drafting, !notification,
              let host = Self.unique(target.recordID, in: hosts), host.row == nil,
              host.record.firstHostID?.utf8.elementsEqual(target.hostID.utf8) == true,
              host.record.deviceID.utf8.elementsEqual(target.deviceID.utf8) else { return .home }
        switch host.state {
        case .connecting, .handshaking, .disconnected: return nil
        case .keyMissing, .rejected, .unverified: return .home
        case .ready: break
        }
        guard !host.catchingUp else { return nil }
        let id = target.workspaceID
        guard host.host.epoch != nil, !host.work.isChiefWorkspace(id),
              host.work.workspaces.count(where: { $0.workspaceID == id }) == 1,
              host.work.workspaces.contains(where: { $0.workspaceID.utf8.elementsEqual(id.utf8) && $0.state == .ready })
        else { return .home }
        return .restore(.chat(recordID: host.id, workspaceID: id))
    }

    private static func unique(_ recordID: String, in hosts: [PhoneHost]) -> PhoneHost? {
        guard hosts.count(where: { $0.id == recordID }) == 1,
              let host = hosts.first(where: { $0.id.utf8.elementsEqual(recordID.utf8) }),
              let pairing = host.record.firstHostID, !pairing.isEmpty, !host.record.deviceID.isEmpty,
              hosts.count(where: { $0.record.firstHostID == pairing }) == 1 else { return nil }
        return host
    }
}
