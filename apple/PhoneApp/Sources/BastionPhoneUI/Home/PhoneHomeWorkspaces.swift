import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

struct PhoneHomeWorkspace: Identifiable {
    let row: PhoneDrawerRow
    let source: PhoneToolActivity.Identity
    let machine: String
    let project: String
    let owner: String
    let projectCreated: UInt64
    var id: PhoneGitKey { PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id) }
}

extension PhoneAgentDetails {
    func current(_ workspace: PhoneHomeWorkspace) -> PhoneHomeWorkspace? {
        guard let live = activeWorkspaces[workspace.id], live.source == workspace.source,
              live.source.hostID.utf8.elementsEqual(workspace.source.hostID.utf8),
              live.row.recordID.utf8.elementsEqual(workspace.row.recordID.utf8),
              live.row.workspace.id.utf8.elementsEqual(workspace.row.workspace.id.utf8),
              live.owner.utf8.elementsEqual(workspace.owner.utf8), live.projectCreated == workspace.projectCreated,
              live.row.projectID.utf8.elementsEqual(workspace.row.projectID.utf8),
              live.row.workspace.created == workspace.row.workspace.created,
              live.row.workspace.branch == workspace.row.workspace.branch,
              live.row.workspace.name == workspace.row.workspace.name else { return nil }
        return live
    }

    func byActivity(at now: Date, clocks: [String: PhoneModel.HostClock] = [:]) -> [(workspace: PhoneHomeWorkspace, activity: Date?)] {
        let ms = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)) ?? 0
        let dates = WorkspaceDates<PhoneDrawerRow>(timeZone: .current, nowMs: ms, rows: [])
        return activeWorkspaces.values.map { workspace in
            let row = workspace.row
            // A malformed newest chat must not hide another chat's valid activity.
            let activity = row.chats.compactMap { chat -> Date? in
                guard !chat.id.isEmpty, chat.activeMs >= chat.createdMs,
                      chat.activeMs >= (row.createdMs ?? 0) else { return nil }
                return dates.reported(row.activityMs(chat, clocks: clocks, through: ms))
            }.max()
            return (workspace: workspace, activity: activity)
        }.sorted {
            if $0.activity != $1.activity { return ($0.activity ?? .distantPast) > ($1.activity ?? .distantPast) }
            return $0.workspace.row.id < $1.workspace.row.id
        }
    }
}

struct PhoneHomeWorkspaces: View {
    let cards: [PhoneHomeValues.Continuation]
    let details: PhoneAgentDetails
    let now: Date
    let shown: Bool
    var clocks: [String: PhoneModel.HostClock] = [:]
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool
    let openWorkspace: @MainActor (PhoneHomeWorkspace) -> Void
    var interacted: @MainActor () -> Void = {}
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    @State private var all = false

    var body: some View {
        let count = details.activeWorkspaces.count
        if !cards.isEmpty || count > 0 {
            ViewThatFits(in: .horizontal) {
                HStack { heading.fixedSize(); Spacer(minLength: H.gap); toggle(count).fixedSize() }
                VStack(alignment: .leading) { heading; toggle(count) }
            }
            .padding(.top, H.sectionTop)
            .onChange(of: count) { _, available in if available == 0 { all = false } }
            if all && count > 0 {
                LazyVStack(alignment: .leading, spacing: H.gap) {
                    ForEach(details.byActivity(at: now, clocks: clocks), id: \.workspace.id) { item in
                        let workspace = item.workspace
                        PhoneProjectWorkspace(
                            row: workspace.row, scope: "home", details: details,
                            open: { _ in openWorkspace(workspace) }, inspect: inspect,
                            label: label(workspace, activity: item.activity))
                            .padding(H.gap)
                            .background(C.surface, in: RoundedRectangle(cornerRadius: H.cardRadius))
                    }
                }
            } else if !cards.isEmpty {
                PhoneHomeContinue(cards: cards, now: now, shown: shown, open: open)
            } else {
                Text("No recent chats to continue.").phoneFont(H.detailSize).foregroundStyle(C.soft)
            }
        }
    }

    private var heading: some View {
        Text(all ? "Workspaces" : "Continue")
            .phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func toggle(_ count: Int) -> some View {
        if count > 0 {
            Button(all ? "Only recent" : "All workspaces (\(count))") {
                interacted()
                all.toggle()
            }
                .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .accessibilityIdentifier("home.workspaces.toggle")
        }
    }

    private func label(_ workspace: PhoneHomeWorkspace, activity: Date?) -> some View {
        let row = workspace.row
        let age = activity.map { PhoneFormat.age(seconds: Int(now.timeIntervalSince($0))) } ?? "Activity unknown"
        let state = row.displayWorkspace.state
        let status = row.chats.isEmpty ? "No chats" : state.spoken
        return HStack(alignment: .top, spacing: H.gap) {
            PhoneProjectBadge(face: row.face, size: H.project, state: state)
            VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                Text(verbatim: row.workspace.name).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                Text(verbatim: "\(workspace.project) · \(workspace.machine)")
                Text(verbatim: "\(PhoneProjectLayout.stage(row)) · \(status) · \(age)")
            }
            .phoneFont(H.detailSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this workspace")
    }
}
