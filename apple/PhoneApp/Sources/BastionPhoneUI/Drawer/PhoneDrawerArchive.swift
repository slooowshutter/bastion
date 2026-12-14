import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer

/// One disclosure for the full drawer and the project rail. A project can
/// have only archives, so start from the Mac's workspaces, not active rows.
struct PhoneDrawerArchive: View {
    typealias Row = PhoneRailArchive.Row
    typealias Choice = PhoneRailArchive.Choice

    struct Group: Identifiable {
        let project: PhoneWorkspaceProject
        let epoch: UInt32
        let rows: [Row]
        let heading: String?
        var id: PhoneWorkspaceProject.ID { project.id }
    }

    struct Listing {
        var groups: [Group] = []
        var partial = false
        var count: Int { groups.reduce(0) { $0 + $1.rows.count } }
    }

    let model: PhoneModel
    let undo: PhoneArchiveUndo
    @Binding var restoring: PhoneArchiveTarget?
    let active: @MainActor () -> Bool
    var project: PhoneWorkspaceProject?
    var epoch: UInt32?
    var openAll: (@MainActor () -> Void)?
    @State private var expanded = false
    @State private var choice: Choice?
    @State private var flow = PhoneArchiveFlow()

    static func heading(_ project: PhoneWorkspaceProject, host: PhoneHost, model: PhoneModel) -> String? {
        let name = project.project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let peers = host.work.projects.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name.lowercased()
        }
        let machine = PhoneArchiveActions.live(model).machine(host.id, named: host.record.name)
        guard ![name, machine].contains(where: { $0.isEmpty }) else { return nil }
        if peers.count > 1 {
            guard let repo = GitHubOrigin.repository(project.project.originURL),
                  peers.count(where: { GitHubOrigin.repository($0.originURL)?.lowercased() == repo.lowercased() }) == 1
            else { return nil }
            return "\(name) · \(repo) · \(machine)"
        }
        return "\(name) · \(machine)"
    }

    static func listing(_ model: PhoneModel) -> Listing {
        var result = Listing()
        for host in model.hosts {
            guard PhoneMachineRow.link(of: host) == .connected, !host.catchingUp,
                  host.commandGeneration > 0, let epoch = host.host.epoch,
                  model.hosts.count(where: { $0.id == host.id }) == 1 else {
                result.partial = true
                continue
            }
            let items = PhoneArchiveTarget.archived(on: host)
            let grouped = Dictionary(grouping: items, by: \.projectID)
            for key in grouped.keys.sorted() {
                guard let archives = grouped[key], let first = archives.first else { continue }
                let candidate = PhoneProject(recordID: host.id, projectID: key, name: first.project,
                                             machine: PhoneRoot.machine(of: host.record))
                guard let project = PhoneWorkspaceProject(candidate, model: model),
                      let rows = Row.list(project, on: host, now: model.hostNow(of: host.id), archives: archives) else {
                    result.partial = true
                    continue
                }
                result.groups.append(Group(project: project, epoch: epoch, rows: rows,
                                            heading: heading(project, host: host, model: model)))
            }
        }
        return result
    }

    private var listing: Listing? {
        guard let project else { return Self.listing(model) }
        guard let host = project.current(model), let epoch, host.host.epoch == epoch,
              let rows = Row.list(project, on: host, now: model.hostNow(of: host.id)) else { return nil }
        return Listing(groups: [Group(project: project, epoch: epoch, rows: rows, heading: nil)])
    }

    private var busy: Bool {
        restoring != nil || flow.busy || undo.offer != nil || undo.confirmation != nil || undo.restoring != nil || undo.failure != nil
    }

    var body: some View {
        if let listing {
            VStack(alignment: .leading, spacing: D.rowInset) {
                HStack(spacing: D.rowInset) {
                    Button { expanded.toggle() } label: {
                        HStack(spacing: D.rowInset) {
                            Image(systemName: "archivebox")
                            Text("Archived")
                            Text(verbatim: String(listing.count)).monospacedDigit()
                            Spacer(minLength: 0)
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        }
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Archived, \(listing.count)" + (listing.partial ? " verified" : ""))
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier(project == nil ? "drawer.archived.toggle" : "rail.archived")
                    if let openAll {
                        Button("Open") { if active() { openAll() } }
                            .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                            .foregroundStyle(C.accent)
                            .accessibilityLabel("Open Archived")
                            .accessibilityIdentifier("drawer.archived")
                    }
                }
                .buttonStyle(PhonePlainStyle())
                if expanded {
                    if let message = flow.message { Text(verbatim: message).foregroundStyle(C.del) }
                    if listing.partial { Text("Some archives could not be verified. Open Archived to check.") }
                    else if listing.count == 0 { Text("No archived workspaces.") }
                    ForEach(listing.groups) { group in
                        if project == nil {
                            Text(verbatim: group.heading ?? "\(group.project.project.name) · \(group.project.choice.machine.name)")
                                .phoneFont(D.detailSize, .semibold)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("drawer.archived.project")
                        }
                        ForEach(group.rows) { row in entry(row, in: group) }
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
                Text(verbatim: (selected.heading.map { $0 + "\n" } ?? "") + selected.row.target.restoreMessage)
            }
            .onChange(of: choice?.current(model)) { if choice?.current(model) == false { choice = nil } }
            .onDisappear { choice = nil; expanded = false }
        }
    }

    @ViewBuilder private func entry(_ row: Row, in group: Group) -> some View {
        Text(verbatim: row.target.name).phoneFont(D.nameSize, .medium).foregroundStyle(C.text)
        Text(verbatim: row.detail(model.hostNow(of: row.id.recordID)))
        if restoring == row.target || undo.restoring == row.target || (row.restoring && !row.failed) {
            ProgressView("Restoring…")
        } else if row.eligible, project != nil || (group.heading != nil && row.distinct(in: group.rows)),
                  flow.step != .restored(row.target) {
            let context = group.heading ?? group.project.choice.machine.name
            Button { choose(row, in: group) } label: {
                Text("Restore…")
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .foregroundStyle(C.accent)
            .disabled(busy)
            .accessibilityLabel(Text(verbatim: "Restore \(row.target.name) on \(context)"))
            .accessibilityIdentifier("\(project == nil ? "drawer" : "rail").restore.\(row.id.recordID).\(row.id.workspaceID)")
        } else {
            Text("Check this workspace on the Mac.")
        }
    }

    private func choose(_ row: Row, in group: Group) {
        guard active(), expanded, choice == nil, !busy,
              let connection = model.connection(ofRecord: row.id.recordID) else { return }
        let selected = Choice(row: row, project: group.project, epoch: group.epoch,
                              connection: connection, heading: group.heading)
        if selected.current(model) { choice = selected }
    }

    private func confirm(_ selected: Choice) async {
        guard active(), expanded, !busy, selected.current(model),
              project == nil ? selected.heading != nil : selected.project == project && selected.epoch == epoch else { return }
        restoring = selected.row.target
        defer { restoring = nil }
        await selected.restore(model, flow: flow)
    }
}
