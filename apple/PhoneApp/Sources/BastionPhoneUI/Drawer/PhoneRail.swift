import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias R = PhoneTheme.Rail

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
    }

    let id: ID
    let source: PhoneDrawerGroups
    let face: ProjectFace?
    let state: PhoneAgentState
    let selected: Bool

    static func list(_ values: PhoneDrawerValues, hosts: [PhoneHost]) -> [Self] {
        guard case .workspace(let record, let workspace, let chat?) = values.place else { return [] }
        var result: [Self] = []
        let grouped = Dictionary(grouping: values.rows.filter(\.fromSyncedHost), by: \.recordID)
        let sources = Dictionary(grouping: values.groupHosts, by: \.recordID)
        for host in hosts {
            guard let matches = sources[host.id], matches.count == 1, let source = matches.first, source.current,
                  let paired = source.hostID, !paired.isEmpty, paired == host.record.firstHostID, source.epoch == host.host.epoch,
                  let connection = source.connectionID, let rows = grouped[host.id] else { continue }
            let projects = Dictionary(grouping: host.work.projects, by: \.projectID)
            let members = Dictionary(grouping: rows, by: \.projectID)
            for project in host.work.projects {
                let key = project.projectID
                guard !key.isEmpty, !project.chief, !project.name.isEmpty, projects[key]?.count == 1,
                      let spaces = members[key], let state = spaces.map(\.workspace.state).min(by: { $0.rawValue < $1.rawValue })
                else { continue }
                let selected = record == host.id && spaces.contains { row in
                    row.workspace.id == workspace && row.chats.contains { $0.id == chat }
                }
                let id = ID(record: host.id, host: paired, epoch: source.epoch, connection: connection, project: key, name: project.name)
                result.append(Self(id: id, source: source, face: spaces.first?.face, state: state, selected: selected))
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
        return projects.count == 1 && projects.first?.name == id.name && projects.first?.chief == false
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
    enum Pick { case reveal, all, home, needs, ideas, settings, project(PhoneRailProject) }

    let shown: Bool
    let place: PhoneDrawerPlace
    let projects: [PhoneRailProject]
    let needs: Int
    let pick: @MainActor (Pick) -> Void
    let close: @MainActor () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                place("Home", "house", "home", .home)
                place("Needs you", "hand.raised", "needs", .needs, count: needs)
                place("Ideas", "lightbulb", "ideas", .ideas)
                Capsule().fill(C.lineStrong)
                    .frame(width: R.divider, height: PhoneTheme.Metric.hairline * 2)
                    .padding(.vertical, R.news)
                ForEach(projects) { project in
                    let active = project.selected
                    let fresh = project.state == .needsYou || project.state == .failed || project.state == .unread
                    Button { pick(.project(project)) } label: {
                        PhoneProjectBadge(face: project.face, size: PhoneTheme.Metric.tap, state: project.state)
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
                    .accessibilityLabel(Text(verbatim: "\(project.id.name), \(project.source.machine), \(project.state.spoken)"))
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityHint("Show this project's workspaces")
                    .accessibilityIdentifier("rail.project.\(project.id.record).\(project.id.project)")
                }
                place("Settings", "gearshape", "settings", .settings)
            }
        }
        .scrollIndicators(.hidden)
        .frame(width: R.width)
        .background(C.drawer.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rail")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .onKeyPress(.escape) {
            guard shown else { return .ignored }
            close()
            return .handled
        }
    }

    private func place(_ name: String, _ symbol: String, _ id: String, _ target: Pick, count: Int = 0) -> some View {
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
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(count > 0 ? "\(name), \(count)" : name)
        .accessibilityIdentifier("rail.\(id)")
    }
}
