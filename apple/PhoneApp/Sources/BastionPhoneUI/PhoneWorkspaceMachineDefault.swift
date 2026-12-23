import BastionKit
import Foundation

/// The fingerprint survives a reconnect. A button that changes it belongs to one live connection.
@MainActor
struct PhoneWorkspaceMachineDefault: Equatable {
    struct Mac: Equatable {
        let link: PhoneMachineLink.ID
        let label: String
        let fingerprint: String
    }

    private static let key = "phone.workspace.newOn"
    let saved: String?
    let machines: [Mac]
    var selected: Mac? { machines.first { $0.fingerprint == saved } }

    init?(_ model: PhoneModel) {
        guard let defaults = model.modelPreferences ?? PhoneStepGroup.openStore else { return nil }
        saved = defaults.string(forKey: Self.key)
        let labels = PhoneArchiveActions.live(model)
        machines = model.hosts.compactMap { host in
            guard let connection = model.connection(ofRecord: host.id),
                  let live = PhoneMachineLink(host.id, hosts: model.hosts, connection: connection,
                                              generation: model.modelListsConnection[host.id, default: 0]),
                  live.id.epoch != nil, live.id.commandGeneration > 0,
                  let pair = PhoneAlertPreferences.Pair(host.record),
                  let key = host.record.hostKey, let bytes = KeyProofs.bytes(hex: key), KeyProofs.isValidKey(bytes),
                  let name = OrganizationAccounts.display(host.record.name), name == host.record.name else { return nil }
            let parts = [host.id, pair.host, pair.device, key]
            let identity = parts.map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
            return Mac(link: live.id, label: labels.machine(host.id, named: name),
                       fingerprint: KeyProofs.fingerprint(Data(identity.utf8)))
        }
    }

    func choose(_ mac: Mac?, in model: PhoneModel, visit: UUID, current: UUID?) -> Bool {
        guard visit == current, Self(model) == self, let defaults = model.modelPreferences ?? PhoneStepGroup.openStore else {
            return false
        }
        if let mac {
            guard machines.contains(mac) else { return false }
            defaults.set(mac.fingerprint, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
        return true
    }
}
