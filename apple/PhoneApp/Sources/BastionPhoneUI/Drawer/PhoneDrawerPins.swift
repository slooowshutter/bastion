import BastionKit
import Foundation
import Observation
import os

/// Keep the revision the menu or swipe actually showed, including an explicit unpin.
struct PhoneDrawerPin: Hashable, Sendable {
    let workspace: BNWorkspace
    let shared: Bool
    let link: PhoneMachineLink.ID?

    func hash(into hasher: inout Hasher) {
        hasher.combine(workspace.workspaceID)
        hasher.combine(workspace.pin.changedMs)
        hasher.combine(link?.source.generation)
    }

    @MainActor static func owner(_ record: String, in model: PhoneModel) -> PhoneMachineLink? {
        guard let connection = model.connection(ofRecord: record),
              let machine = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                             generation: model.modelListsConnection[record, default: 0]),
              machine.id.epoch != nil, machine.id.commandGeneration > 0 else { return nil }
        return machine
    }

    @MainActor func current(in model: PhoneModel) -> PhoneMachineLink? {
        guard let link, let owner = Self.owner(link.source.recordID, in: model), owner.id == link,
              owner.host.work.supportsWorkspacePins == shared else { return nil }
        if shared {
            guard owner.host.work.workspacePinTarget(workspace) != nil else { return nil }
        } else {
            let matches = owner.host.work.workspaces.filter { $0.workspaceID == workspace.workspaceID }
            guard matches.count == 1, let space = matches.first, space.state == .ready,
                  space.projectID == workspace.projectID, space.createdMs == workspace.createdMs else { return nil }
        }
        return owner
    }
}

@MainActor @Observable
final class PhonePins {
    private static let key = "phone.drawer.pins"
    private let defaults: UserDefaults
    private(set) var ids: Set<String>
    private var pending: Set<String> = []
    var failure: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ids = Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    func toggle(_ id: String) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        defaults.set(ids.sorted(), forKey: Self.key)
    }

    /// Only the host stream can replace a local decision, even if a command already succeeded.
    func display(in values: inout PhoneDrawerValues, model: PhoneModel) {
        values.pinned = ids
        values.pinTargets = [:]
        for host in model.hosts {
            let link = PhoneDrawerPin.owner(host.id, in: model)?.id
            let shared = host.work.supportsWorkspacePins
            for space in host.work.workspaces {
                let id = PhoneStageChip.key(recordID: host.id, workspaceID: space.workspaceID)
                values.pinTargets[id] = PhoneDrawerPin(workspace: space, shared: shared, link: link)
                if shared && space.hasPin {
                    if space.isPinned { values.pinned.insert(id) } else { values.pinned.remove(id) }
                }
            }
        }
    }

    /// Never retire an unrelated local pin or one from an unverified, cached snapshot.
    func reconcile(_ targets: [String: PhoneDrawerPin], model: PhoneModel) {
        let decided = ids.filter { id in
            guard let target = targets[id], target.shared, target.workspace.hasPin,
                  let owner = target.current(in: model) else { return false }
            return id == PhoneStageChip.key(recordID: owner.host.id, workspaceID: target.workspace.workspaceID)
        }
        guard !decided.isEmpty else { return }
        ids.subtract(decided)
        defaults.set(ids.sorted(), forKey: Self.key)
    }

    func change(_ pinned: Bool, row: PhoneDrawerRow, source: PhoneDrawerGroups,
                target: PhoneDrawerPin?, model: PhoneModel) async {
        guard !pending.contains(row.id) else { return }
        guard let target, let owner = target.current(in: model), owner.host.id == row.recordID,
              row.currentHost(source, in: model) != nil, row.menu?.ready == true,
              target.workspace.workspaceID == row.workspace.id, target.workspace.projectID == row.projectID,
              target.workspace.createdMs == UInt64(exactly: row.workspace.created),
              (target.shared && target.workspace.hasPin ? target.workspace.isPinned : ids.contains(row.id)) != pinned
        else {
            failure = "The workspace or connection changed. Check its current pin and try again."
            return
        }
        failure = nil
        guard target.shared else {
            toggle(row.id)
            return
        }
        pending.insert(row.id)
        defer { pending.remove(row.id) }
        do {
            _ = try await owner.connection.setWorkspacePin(target.workspace, pinned: pinned,
                generation: owner.id.commandGeneration, expectedHostID: owner.id.source.hostID)
            if PhoneDrawerPin.owner(row.recordID, in: model)?.id != owner.id {
                failure = "The connection changed. Check this workspace’s pin on your Mac."
            }
        } catch {
            let log = Logger(subsystem: "com.marclamy.bastion", category: "phone-pins")
            log.error("Changing workspace pin failed: \(String(describing: error), privacy: .private)")
            failure = "Your Mac didn’t confirm the pin change. Check the workspace and try again."
        }
    }
}
