import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer

struct PhoneRailArchive: View {
    struct Row: Identifiable, Equatable {
        let target: PhoneArchiveTarget
        let number: UInt32?
        let restoring: Bool
        let failed: Bool
        let eligible: Bool
        var id: PhoneGitKey { target.id }

        func detail(_ now: Date) -> String {
            [target.branch, number.map { "PR #\($0)" }, target.archiveAge(now)]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }

        static func list(_ project: PhoneWorkspaceProject, on host: PhoneHost, now: Date) -> [Self]? {
            guard host.id == project.id.recordID, host.record.firstHostID == project.id.pairedID,
                  host.work.projects.filter({ $0.projectID == project.id.projectID }) == [project.project],
                  PhoneMachineRow.link(of: host) == .connected, !host.catchingUp else { return nil }
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            var result: [Self] = []
            for item in PhoneArchiveTarget.archived(on: host) where item.projectID == project.id.projectID {
                let id = item.id.workspaceID
                guard spaces[id]?.count == 1, let space = spaces[id]?.first else { return nil }
                var number: UInt32?
                if let progress = host.work.progress[id], progress.workspaceID == id {
                    number = PhoneDrawerReview.verified(PhoneShip.reference(in: progress), in: progress, project: project.project)
                }
                let failed = !space.error.message.isEmpty
                let restoring = space.state == .restoring
                let eligible = (!restoring || failed) && !item.branch.isEmpty && !item.name.isEmpty &&
                    item.archiveAge(now) != nil && space.movedToHostID.isEmpty && space.movedMs == 0 && space.moveID.isEmpty
                result.append(Self(target: item, number: number, restoring: restoring, failed: failed, eligible: eligible))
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

        @MainActor func current(_ model: PhoneModel) -> Bool {
            guard row.eligible, let host = project.current(model), host.host.epoch == epoch,
                  model.connection(ofRecord: host.id) === connection else { return false }
            return Row.list(project, on: host, now: model.hostNow(of: host.id))?.contains(row) == true
        }
    }

    let project: PhoneWorkspaceProject
    let epoch: UInt32
    let model: PhoneModel
    let undo: PhoneArchiveUndo
    @Binding var restoring: PhoneArchiveTarget?
    let active: @MainActor () -> Bool
    @State private var expanded = false
    @State private var choice: Choice?
    @State private var flow = PhoneArchiveFlow()

    var body: some View {
        let now = model.hostNow(of: project.id.recordID)
        if let host = project.current(model), host.host.epoch == epoch,
           let rows = Row.list(project, on: host, now: now) {
            VStack(alignment: .leading, spacing: D.rowInset) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: D.rowInset) {
                        Image(systemName: "archivebox")
                        Text("Archived")
                        Text(verbatim: String(rows.count)).monospacedDigit()
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Archived, \(rows.count)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("rail.archived")
                if expanded {
                    if let message = flow.message { Text(verbatim: message).foregroundStyle(C.del) }
                    if rows.isEmpty { Text("No archived workspaces.") }
                    ForEach(rows) { row in
                        Text(verbatim: row.target.name).phoneFont(D.nameSize, .medium).foregroundStyle(C.text)
                        Text(verbatim: row.detail(now))
                        if restoring == row.target || undo.restoring == row.target || (row.restoring && !row.failed) {
                            ProgressView("Restoring…")
                        } else if row.eligible && flow.step != .restored(row.target) {
                            Button { choose(row) } label: {
                                Text("Restore…")
                                    .frame(minHeight: PhoneTheme.Metric.tap)
                                    .contentShape(Rectangle())
                            }
                                .buttonStyle(PhonePlainStyle())
                                .foregroundStyle(C.accent)
                                .disabled(restoring != nil || undo.restoring != nil || flow.busy)
                                .accessibilityLabel(Text(verbatim: "Restore \(row.target.name) on \(project.choice.machine.name)"))
                                .accessibilityIdentifier("rail.restore.\(row.id.recordID).\(row.id.workspaceID)")
                        } else {
                            Text("Check this workspace on the Mac.")
                        }
                    }
                }
            }
            .padding(.horizontal, D.side)
            .padding(.top, D.sectionTop)
            .phoneFont(D.detailSize)
            .foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
            .alert(
                choice.map { PhoneArchiveSheet.Confirmation.restore($0.row.target).title(.live(model)) } ?? "",
                isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
                presenting: choice
            ) { selected in
                Button("Restore") { Task { await confirm(selected) } }
                Button("Cancel", role: .cancel) {}
            } message: { selected in
                Text(verbatim: selected.row.target.restoreMessage)
            }
            .onDisappear { choice = nil; expanded = false }
        }
    }

    private func choose(_ row: Row) {
        guard active(), expanded, choice == nil, !flow.busy, restoring == nil, undo.restoring == nil,
              let connection = model.connection(ofRecord: row.id.recordID) else { return }
        let selected = Choice(row: row, project: project, epoch: epoch, connection: connection)
        if selected.current(model) { choice = selected }
    }

    private func confirm(_ selected: Choice) async {
        guard active(), expanded, !flow.busy, restoring == nil, undo.restoring == nil,
              selected.project == project, selected.epoch == epoch, selected.current(model) else { return }
        let target = selected.row.target
        if undo.offer?.target == target { undo.clear() }
        restoring = target
        defer { restoring = nil }
        await flow.restore(target, actions: .live(model), connectionID: project.connection)
    }
}
