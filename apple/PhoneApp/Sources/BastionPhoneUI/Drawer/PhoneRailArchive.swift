import BastionKit
import SwiftUI

struct PhoneRailArchive: View {
    struct Row: Identifiable, Equatable {
        let target: PhoneArchiveTarget
        let workspace: BNWorkspace
        let generation: Int
        let device: String
        let number: UInt32?
        let restoring: Bool
        let failed: Bool
        let eligible: Bool
        var id: PhoneGitKey { target.id }

        func detail(_ now: Date) -> String {
            [target.branch, number.map { "PR #\($0)" }, target.archiveAge(now)]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }

        func distinct(in rows: [Self]) -> Bool {
            rows.count(where: { $0.target.name == target.name && $0.target.branch == target.branch }) == 1
        }

        static func list(_ project: PhoneWorkspaceProject, on host: PhoneHost, now: Date,
                         archives: [PhoneArchiveTarget]? = nil) -> [Self]? {
            guard host.id == project.id.recordID, host.record.firstHostID == project.id.pairedID,
                  host.work.projects.filter({ $0.projectID == project.id.projectID }) == [project.project],
                  PhoneMachineRow.link(of: host) == .connected, !host.catchingUp else { return nil }
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            var result: [Self] = []
            for item in archives ?? PhoneArchiveTarget.archived(on: host) where item.projectID == project.id.projectID {
                let id = item.id.workspaceID
                guard spaces[id]?.count == 1, let space = spaces[id]?.first,
                      space.workspaceID.utf8.elementsEqual(id.utf8),
                      space.projectID.utf8.elementsEqual(project.id.projectID.utf8) else { return nil }
                var number: UInt32?
                if let progress = host.work.progress[id], progress.workspaceID == id {
                    number = PhoneDrawerReview.verified(PhoneShip.reference(in: progress), in: progress, project: project.project)
                }
                let failed = !space.error.message.isEmpty
                let restoring = space.state == .restoring
                let eligible = (!restoring || failed) && !item.branch.isEmpty && !item.name.isEmpty &&
                    item.archiveAge(now) != nil && space.movedToHostID.isEmpty && space.movedMs == 0 && space.moveID.isEmpty
                result.append(Self(target: item, workspace: space, generation: host.commandGeneration,
                                   device: host.record.deviceID, number: number, restoring: restoring, failed: failed, eligible: eligible))
            }
            return result
        }
    }

    /// Keep the original connection alive through confirmation. A new archive of
    /// the same branch is a different choice, even if it has the same name.
    struct Choice {
        let row: Row
        let project: PhoneWorkspaceProject
        let epoch: UInt32
        let connection: Connection
        var heading: String?

        @MainActor func current(_ model: PhoneModel) -> Bool {
            guard row.eligible, let host = project.current(model), host.host.epoch == epoch,
                  model.connection(ofRecord: host.id) === connection, row.generation > 0, !row.device.isEmpty,
                  let rows = Row.list(project, on: host, now: model.hostNow(of: host.id)),
                  rows.contains(row), let live = rows.first(where: { $0.id == row.id }),
                  live.workspace.branch.utf8.elementsEqual(row.workspace.branch.utf8),
                  live.workspace.name.utf8.elementsEqual(row.workspace.name.utf8) else { return false }
            if let heading {
                guard heading == PhoneDrawerArchive.heading(project, host: host, model: model), row.distinct(in: rows)
                else { return false }
            }
            return true
        }

        @MainActor func restore(_ model: PhoneModel, flow: PhoneArchiveFlow) async {
            guard current(model) else { return }
            await flow.restore(row.target, actions: .live(model), connectionID: project.connection) {
                guard current(model) else { throw PhoneCreateError(message: "The archive changed. Check Archived again.") }
                let reply = try await connection.restoreWorkspace(row.workspace, generation: row.generation,
                                                                   expectedHostID: project.id.pairedID)
                guard let host = project.current(model), host.host.epoch == epoch,
                      host.commandGeneration == row.generation, host.record.deviceID == row.device,
                      model.connection(ofRecord: host.id) === connection else {
                    throw PhoneCreateError(message: "The Mac changed. Check Archived again.")
                }
                return reply
            }
        }
    }

    let project: PhoneWorkspaceProject
    let epoch: UInt32
    let model: PhoneModel
    let undo: PhoneArchiveUndo
    @Binding var restoring: PhoneArchiveTarget?
    let active: @MainActor () -> Bool

    var body: some View {
        PhoneDrawerArchive(model: model, undo: undo, restoring: $restoring, active: active,
                           project: project, epoch: epoch)
    }
}
