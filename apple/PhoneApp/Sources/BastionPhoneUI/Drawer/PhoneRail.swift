import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias R = PhoneTheme.Rail
private typealias D = PhoneTheme.Drawer

extension PhoneTheme {
    /// Rail-only position and transition from d4-rail.tsx.
    enum Rail {
        static let width: CGFloat = 68
        static let full: CGFloat = 354
        static let flick: CGFloat = 0.12
        static let threshold: CGFloat = 0.55
        static let dim: CGFloat = 0.14
        static let radius: CGFloat = 22
        static let lag: CGFloat = 30
        static let fade: CGFloat = 90
        static let icon: CGFloat = 21
        static let spacing: CGFloat = 5
        static let divider: CGFloat = 28
        static let marker: CGFloat = 4
        static let selected: CGFloat = 34
        static let news: CGFloat = 8
        static let badge: CGFloat = 19
        static let number: CGFloat = 11
        static let account: CGFloat = 48
        static let ring: CGFloat = 46
        static let dotGap: CGFloat = 2
    }
}

enum PhoneRailPosition {
    case closed, rail, drawer

    static func landing(from shift: CGFloat, delta: CGSize, velocity: CGFloat, full: CGFloat) -> Self? {
        guard abs(delta.width) > abs(delta.height) else { return nil }
        let end = max(0, min(full, shift + delta.width)) + velocity * R.flick
        if end > (R.width + full) / 2 { return .drawer }
        return end > R.width * R.threshold ? .rail : .closed
    }
}

struct PhoneRailProject: Identifiable {
    struct ID: Hashable {
        let record: String
        let host: String
        let epoch: UInt32?
        let connection: ObjectIdentifier
        let project: String
        let name: String
        let organization: String
        let created: UInt64
        let kind: Int
        let repository: String?

        func matches(_ value: BNProject) -> Bool {
            !value.chief && value.projectID == project && value.name == name &&
                value.organizationID == organization && value.createdMs == created && value.kind.rawValue == kind &&
                (value.kind == .git ? GitHubOrigin.repository(value.originURL) : nil) == repository
        }
    }

    let id: ID
    let source: PhoneDrawerGroups
    let face: ProjectFace?
    let state: PhoneAgentState?
    let selected: Bool

    static func list(_ values: PhoneDrawerValues, hosts: [PhoneHost]) -> [Self] {
        guard case .workspace(let record, let workspace, let chat?) = values.place else { return [] }
        var result: [Self] = []
        let grouped = Dictionary(grouping: values.rows.filter(\.fromSyncedHost), by: \.recordID)
        let sources = Dictionary(grouping: values.groupHosts, by: \.recordID)
        for host in hosts {
            guard let matches = sources[host.id], matches.count == 1, let source = matches.first, source.current,
                  let paired = source.hostID, !paired.isEmpty, paired == host.record.firstHostID, source.epoch == host.host.epoch,
                  let connection = source.connectionID else { continue }
            let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
            let members = Dictionary(grouping: grouped[host.id] ?? [], by: \.projectID)
            for project in host.work.projects {
                let key = project.projectID
                let spaces = members[key] ?? []
                guard !key.isEmpty, !project.chief, !project.name.isEmpty, projects[key]?.count == 1,
                      !spaces.isEmpty || project.kind == .git || project.kind == .folder
                else { continue }
                let state = spaces.map(\.workspace.state).min(by: { $0.rawValue < $1.rawValue })
                let selected = record == host.id && spaces.contains { row in
                    row.workspace.id == workspace && row.chats.contains { $0.id == chat }
                }
                let id = ID(record: host.id, host: paired, epoch: source.epoch, connection: connection, project: key,
                            name: project.name, organization: project.organizationID, created: project.createdMs,
                            kind: project.kind.rawValue, repository: project.kind == .git ? GitHubOrigin.repository(project.originURL) : nil)
                result.append(Self(id: id, source: source, face: spaces.first?.face ?? ProjectFace.of(project),
                                   state: state, selected: selected))
            }
        }
        return result.filter(\.selected).count == 1 ? result : []
    }

    func scoped(_ values: PhoneDrawerValues) -> PhoneDrawerValues {
        var copy = values
        copy.rows = values.rows.filter { $0.fromSyncedHost && $0.recordID == id.record && $0.projectID == id.project }
        return copy
    }

    @MainActor func current(_ model: PhoneModel) -> Bool {
        guard let host = model.hosts.first(where: { $0.id == id.record }),
              let connection = model.connection(ofRecord: id.record), source.isLive(on: host, connection: connection)
        else { return false }
        let projects = host.work.projects.filter { $0.projectID == id.project }
        return projects.count == 1 && projects.first.map(id.matches) == true
    }

    @MainActor func startTarget(in model: PhoneModel, busy: Bool) -> PhoneWorkspaceProject? {
        guard !busy, current(model),
              let host = model.hosts.first(where: { $0.id == id.record }),
              let choice = PhoneRoot.projects(of: [host]).first(where: { $0.projectID == id.project }),
              let target = PhoneWorkspaceProject(choice, model: model),
              target.id.pairedID == id.host, target.connection == id.connection
        else { return nil }
        return target
    }
}

struct PhoneRailComposerFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value.append(contentsOf: nextValue()) }
}

private struct PhoneRailCoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var phoneRailCovered: Bool {
        get { self[PhoneRailCoverKey.self] }
        set { self[PhoneRailCoverKey.self] = newValue }
    }
}

struct PhoneRail: View {
    enum Pick {
        case reveal, all, home, dashboard, needs, ideas, machines, settings
        case project(PhoneRailProject), start(PhoneWorkspaceProject)
    }

    let shown: Bool
    let place: PhoneDrawerPlace
    let projects: [PhoneRailProject]
    let needs: Int
    let pick: @MainActor (Pick) -> Void
    let close: @MainActor () -> Void
    var panel: PhoneRailProject.ID?
    var target: PhoneWorkspaceProject?
    var owner = PhoneDrawerValues()
    var usage: PhoneDrawerUsage?
    var meter: Binding<PhoneUsageLoader?>?
    var home: PhoneRailHome?
    var attention: PhoneRailNeeds?
    var ideas: PhoneRailIdeas?
    var archive: PhoneRailArchive?
    var hasPanel: Bool { panel != nil || home != nil || attention != nil || ideas != nil }

    func panelTarget(_ project: PhoneRailProject, in model: PhoneModel) -> PhoneWorkspaceProject? {
        guard !shown, panel == project.id, let target, target.id.recordID == project.id.record,
              target.id.pairedID == project.id.host, target.connection == project.id.connection,
              project.id.matches(target.project), let host = target.current(model), host.host.epoch == project.id.epoch,
              PhoneDrawerGroups.live(model).filter({ $0.recordID == host.id }) == [project.source],
              project.source.machine == target.choice.machine.name,
              OrganizationAccounts.display(project.source.machine) == project.source.machine,
              OrganizationAccounts.display(project.id.name) == project.id.name,
              model.hosts.count(where: { $0.record.name.caseInsensitiveCompare(project.source.machine) == .orderedSame }) == 1,
              host.work.projects.count(where: { !$0.chief && $0.name.caseInsensitiveCompare(project.id.name) == .orderedSame }) == 1
        else { return nil }
        return target
    }

    var body: some View {
        VStack(spacing: R.spacing) {
            ScrollView {
                places
            }
            .scrollIndicators(.hidden)
            if shown || hasPanel {
                machines
                PhoneDrawerAccount(values: owner, usage: usage, open: { pick(.settings) }, rail: true, meter: meter)
                    .id(usage?.id)
            }
        }
        .frame(width: R.width)
        .background(C.drawer.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rail")
        .accessibilityAddTraits(shown ? .isModal : [])
        .accessibilityAction(.escape, close)
        .onKeyPress(.escape) {
            guard shown else { return .ignored }
            close()
            return .handled
        }
    }

    private var places: some View {
        VStack(spacing: 0) {
            place("Home", "house", "home", .home, active: home != nil)
            place("Needs you", "hand.raised", "needs", .needs, count: needs, active: attention != nil)
            place("Ideas", "lightbulb", "ideas", .ideas, active: ideas != nil)
            Capsule().fill(C.lineStrong)
                .frame(width: R.divider, height: PhoneTheme.Metric.hairline * 2)
                .padding(.vertical, R.news)
            ForEach(projects) { project in
                let active = home == nil && attention == nil && ideas == nil && (panel.map { $0 == project.id } ?? project.selected)
                let fresh = project.state == .needsYou || project.state == .failed || project.state == .unread
                Button { pick(.project(project)) } label: {
                    PhoneProjectBadge(face: project.face, size: PhoneTheme.Metric.tap, state: project.state ?? .idle)
                        .frame(width: R.width)
                        .padding(.vertical, R.spacing)
                        .overlay(alignment: .leading) {
                            if active || fresh {
                                Capsule().fill(C.text).frame(width: R.marker, height: active ? R.selected : R.news)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(Text(verbatim: "\(project.id.name), \(project.source.machine), \(project.state?.spoken ?? "No active workspaces")"))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityHint(panel == project.id ? "Back to project rail" : "Show this project's workspaces")
                .accessibilityIdentifier("rail.project.\(project.id.record).\(project.id.project)")
            }
            newWorkspace
        }
    }

    private var newWorkspace: some View {
        let label = target.map { "New workspace in \($0.choice.name), \($0.choice.machine.name)" } ?? "New workspace unavailable"
        return Button {
            if let target { pick(.start(target)) }
        } label: {
            Image(systemName: "plus")
                .phoneFont(R.radius, .medium)
                .foregroundStyle(target == nil ? C.faint : C.accent)
                .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                .background(C.surface, in: Circle())
                .overlay(Circle().stroke(C.line, lineWidth: PhoneTheme.Metric.hairline))
                .frame(width: R.width)
                .padding(.vertical, R.spacing)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(target == nil)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier("rail.new")
    }

    private var machines: some View {
        let label = (["Machines"] + owner.machines.map { "\($0.machine.name), \($0.stateWord)" }).joined(separator: ", ")
        return Button { pick(.machines) } label: {
            VStack(spacing: R.dotGap) {
                Image(systemName: "desktopcomputer")
                    .phoneFont(R.icon, .medium)
                    .foregroundStyle(C.soft)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: D.machineDot), spacing: R.dotGap)], spacing: R.dotGap) {
                    ForEach(owner.machines.indices, id: \.self) { index in
                        let mac = owner.machines[index]
                        Circle().fill(mac.link == .connected ? mac.machine.color : mac.stateColor)
                            .frame(width: D.machineDot, height: D.machineDot)
                    }
                }
                .frame(width: R.divider)
            }
            .frame(width: R.width)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier("rail.machines")
    }

    private func place(_ name: String, _ symbol: String, _ id: String, _ target: Pick, count: Int = 0, active: Bool = false) -> some View {
        Button { pick(target) } label: {
            Image(systemName: symbol)
                .phoneFont(R.icon, .medium)
                .foregroundStyle(C.body)
                .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                .background(C.surface, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(String(count))
                            .phoneFont(R.number, .bold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, R.marker)
                            .frame(minWidth: R.badge, minHeight: R.badge)
                            .background(C.orange, in: Capsule())
                            .offset(x: R.spacing, y: -R.marker)
                    }
                }
                .frame(width: R.width)
                .padding(.vertical, R.spacing)
                .overlay(alignment: .leading) {
                    if active { Capsule().fill(C.text).frame(width: R.marker, height: R.selected) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(count > 0 ? "\(name), \(count)" : name)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("rail.\(id)")
    }
}
