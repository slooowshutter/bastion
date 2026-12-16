import BastionKit
import SwiftUI

/// The list can fold a family or show a failed outcome in place of the raw
/// chat state. Keep the matched chats before folding and their original data.
@MainActor struct PhoneAgentActivity {
    let home: PhoneHomeValues
    let filter: PhoneAgentsFilter
    let groups: [PhoneAgentsFilter.Group]
    let details: PhoneAgentDetails
    let controls: PhoneAgentControls
    let route: PhoneAgentApproval.Route
    let visible: @MainActor () -> Bool
    let now: Date
    let clocks: [String: PhoneModel.HostClock]
    let open: @MainActor (PhoneDrawerRow, String) -> Bool

    struct Member: Equatable {
        let repository: PhoneHomeOrganizations.Repository
        let workspace: String
        let workspaceCreated: Int
        let created: UInt64
        let target: PhoneAgentDetails.Target?
    }

    struct Selection {
        let revisions: [PhoneChatRef: PhoneDrawerChat]
        let home: PhoneHomeValues
        let members: [PhoneChatRef: Member]

        init?(home: PhoneHomeValues, groups: [PhoneAgentsFilter.Group], details: PhoneAgentDetails) {
            let originals = Dictionary(grouping: home.rows) { PhoneGitKey(recordID: $0.recordID, workspaceID: $0.workspace.id) }
            var counts = [PhoneChatRef: Int]()
            for row in home.rows {
                for chat in row.chats { counts[PhoneChatRef(recordID: row.recordID, chatID: chat.id), default: 0] += 1 }
            }
            var members = [PhoneChatRef: Member]()
            var revisions = [PhoneChatRef: PhoneDrawerChat]()
            var scoped = home
            scoped.rows = []
            for group in groups {
                let project = home.organizations.repository(group.project)
                for shown in group.rows {
                    let key = PhoneGitKey(recordID: shown.recordID, workspaceID: shown.workspace.id)
                    guard let rows = originals[key], rows.count == 1, var row = rows.first,
                          !row.recordID.isEmpty, !row.workspace.id.isEmpty, row.workspace.created > 0,
                          row.recordID.utf8.elementsEqual(group.project.recordID.utf8),
                          row.projectID.utf8.elementsEqual(group.project.projectID.utf8),
                          row.recordID.utf8.elementsEqual(shown.recordID.utf8),
                          row.workspace.id.utf8.elementsEqual(shown.workspace.id.utf8),
                          row.projectID.utf8.elementsEqual(shown.projectID.utf8),
                          row.workspace.created == shown.workspace.created else { return nil }
                    let agents = Dictionary(grouping: details.agents(row), by: \.chat.id)
                    let chats = Dictionary(grouping: row.chats, by: \.id)
                    row.chats = []
                    for hit in shown.chats {
                        let ref = PhoneChatRef(recordID: row.recordID, chatID: hit.id)
                        guard !hit.id.isEmpty, counts[ref] == 1, members[ref] == nil,
                              let original = chats[hit.id]?.first, original.id.utf8.elementsEqual(hit.id.utf8),
                              original.createdMs > 0 else { return nil }
                        var displayed = original
                        displayed.state = original.displayState
                        guard displayed == hit else { return nil }
                        let target = agents[hit.id]?.first?.target
                        guard !row.fromSyncedHost || (target != nil && agents[hit.id]?.count == 1) else { return nil }
                        row.chats.append(original)
                        // The relative age changes on a clock tick even when the chat has not changed.
                        displayed.age = ""
                        revisions[ref] = displayed
                        members[ref] = Member(repository: project, workspace: row.workspace.id, workspaceCreated: row.workspace.created,
                                              created: original.createdMs, target: target)
                    }
                    scoped.rows.append(row)
                }
            }
            let records = Set(scoped.rows.map(\.recordID))
            scoped.machines.removeAll { !records.contains($0.recordID) }
            if scoped.rows.allSatisfy({ $0.fromSyncedHost && home.syncedRecordIDs?.contains($0.recordID) == true }) {
                scoped.waiting = nil
            }
            self.home = scoped
            self.members = members
            self.revisions = revisions
        }
    }

    @State private var visit = UUID()
    @State private var expanded: [PhoneChatRef: Member]?
    @State private var listing: UUID?
    @State private var unavailable = false
}

extension PhoneAgentActivity: View {
    private var available: Bool { visible() && route.visible() }
    var selection: Selection? { Selection(home: home, groups: groups, details: details) }

    // An old button may still be mounted while a host event is being rendered.
    func current(_ shown: Selection) -> Selection? {
        let model = route.notifier.model
        guard available, model.presence.active else { return nil }
        var latest = home
        latest.rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: now)
        latest.projects = PhoneRoot.dashboardProjects(model.hosts)
        latest.organizations = PhoneHomeOrganizations(model.hosts, rows: latest.rows)
        let live = controls.details(in: latest)
        let models = filter.query.isEmpty ? [:] : controls.treeModels(in: latest, details: live)
        let matches = filter.groups(rows: latest.rows, projects: latest.projects, page: .agents,
                                    organizations: latest.organizations, models: models)
        guard let selected = Selection(home: latest, groups: matches, details: live),
              shown.members == selected.members, shown.revisions == selected.revisions
        else { return nil }
        return selected
    }

    func follow(_ row: PhoneDrawerRow, chatID: String?, in shown: Selection) -> Bool {
        guard let chatID, let live = current(shown) else { return false }
        let ref = PhoneChatRef(recordID: row.recordID, chatID: chatID)
        guard let target = shown.members[ref]?.target, target.id.chatID.utf8.elementsEqual(chatID.utf8),
              target.id.recordID.utf8.elementsEqual(row.recordID.utf8),
              target.id.workspaceID.utf8.elementsEqual(row.workspace.id.utf8),
              target.workspaceCreated == UInt64(exactly: row.workspace.created),
              let original = row.chats.first(where: { $0.id == chatID }),
              let fresh = live.home.rows.first(where: { $0.recordID == ref.recordID && $0.workspace.id == target.id.workspaceID }),
              let chat = fresh.chats.first(where: { $0.id == chatID }), chat.replySequence == original.replySequence,
              chat.activeMs == original.activeMs, chat.displayState == original.displayState,
              chat.title.utf8.elementsEqual(original.title.utf8), controls.currentDashboardRow(fresh, in: home),
              PhoneActivity(home: live.home, now: Date(), clocks: clocks).hours.contains(where: { hour in
                  hour.updates.contains { $0.id == ref }
              }) else { return false }
        return open(fresh, chatID)
    }

    var body: some View {
        let shown = visit
        let snapshot = expanded == nil || !available ? nil : selection
        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Button {
                guard available, shown == visit, listing == nil else { return }
                if expanded != nil || unavailable { close(); return }
                guard let selected = selection, current(selected) != nil else { unavailable = true; return }
                expanded = selected.members
            } label: {
                HStack {
                    Label("Activity", systemImage: "chart.bar.xaxis")
                    Spacer()
                    Text(now, format: .dateTime.weekday().day().month().hour().minute())
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: expanded == nil ? "chevron.forward" : "chevron.down").accessibilityHidden(true)
                }
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onKeyPress(.escape) {
                guard expanded != nil || unavailable, listing == nil else { return .ignored }
                close()
                return .handled
            }
            .accessibilityHint("Latest update of each matching chat in the last 24 hours.")
            .accessibilityValue(expanded == nil ? "Collapsed" : "Expanded")
            .accessibilityIdentifier("agents.activity")
            if unavailable {
                Text("Activity unavailable. Check the latest list of agents.").font(.footnote).foregroundStyle(.secondary)
            } else if let snapshot, expanded == snapshot.members {
                let report = PhoneActivity(home: snapshot.home, now: Date(), clocks: clocks)
                PhoneActivityCard(activity: report, activityID: "agents.activity.report") {
                    guard visit == shown, expanded == snapshot.members, listing == nil, current(snapshot) != nil else { return }
                    listing = UUID()
                }
                .sheet(isPresented: Binding(get: { listing != nil }, set: { if !$0 { listing = nil } })) {
                    let token = listing
                    PhoneActivityList(activity: report) { row, id in
                        guard visit == shown, let token, listing == token, expanded == snapshot.members else { return false }
                        return follow(row, chatID: id, in: snapshot)
                    }
                }
            }
        }
        .onChange(of: expanded != nil && expanded != snapshot?.members) { _, expired in if expired { close() } }
        .onChange(of: available) { _, active in if !active { close() } }
        .onDisappear { close() }
    }

    private func close() {
        visit = UUID()
        expanded = nil
        listing = nil
        unavailable = false
    }
}
