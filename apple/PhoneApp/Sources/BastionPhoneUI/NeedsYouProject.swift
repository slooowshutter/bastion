import BastionKit
import SwiftUI

struct NeedsYouProject: Identifiable, Equatable, Sendable {
    struct ID: Hashable, Sendable {
        let recordID: String
        let projectID: String
    }

    let id: ID
    let label: String
    let machine: PhoneMachine
    let face: ProjectFace?

    static func options(_ projects: [ID: PhoneProject], machines: [NeedsYouFilter.Machine]) -> [Self] {
        let names = Dictionary(uniqueKeysWithValues: machines.map { ($0.id, $0.label) })
        let groups = Dictionary(grouping: projects.keys) { key in
            (projects[key]?.name ?? "") + " · " + (names[key.recordID] ?? "Mac")
        }
        return groups.keys.sorted().flatMap { label in
            let ids = groups[label, default: []].sorted { ($0.recordID, $0.projectID) < ($1.recordID, $1.projectID) }
            return ids.enumerated().compactMap { index, id -> Self? in
                guard let project = projects[id] else { return nil }
                return Self(
                    id: id, label: ids.count == 1 ? label : "\(label) (\(index + 1))", machine: project.machine,
                    face: project.face)
            }
        }
    }
}

private typealias N = PhoneTheme.NeedsYou
private typealias M = PhoneTheme.Metric
private typealias C = PhoneTheme.Color

struct NeedsYouProjectMenu: View {
    @Binding var filter: NeedsYouFilter
    let projects: [NeedsYouProject]

    var body: some View {
        let selected = projects.first { $0.id == filter.projectID }
        let label = filter.projectID == nil ? "All projects" : selected?.label ?? "Selected project"
        Menu {
            Picker("Project", selection: $filter.projectID) {
                Text("All projects").tag(NeedsYouProject.ID?.none)
                if let id = filter.projectID, selected == nil {
                    Text("No items in this project").tag(Optional(id)).disabled(true)
                }
                ForEach(projects) { project in
                    Label {
                        Text(verbatim: project.label)
                    } icon: {
                        PhoneProjectBadge(face: project.face, size: N.headIcon)
                    }
                    .accessibilityHidden(false)
                    .accessibilityLabel(Text(verbatim: project.label))
                    .tag(Optional(project.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: N.laterGap) {
                if let selected {
                    PhoneProjectBadge(face: selected.face, size: N.headIcon)
                    PhoneDot(color: selected.machine.color, size: M.hostDotSmall)
                } else {
                    Image(systemName: "folder")
                }
                Text(verbatim: label).lineLimit(1)
                Image(systemName: "chevron.down").phoneFont(N.laterIcon, .semibold)
            }
            .phoneFont(N.linkSize, .medium)
            .foregroundStyle(filter.projectID == nil ? C.soft : C.text)
            .frame(minHeight: M.tap)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .accessibilityLabel("Project")
        .accessibilityValue(label)
        .accessibilityIdentifier("needsYou.filter.project")
    }
}

/// A tap on an old card must not follow a replacement workspace or a new connection.
struct NeedsYouTestDestination: Equatable {
    let hostID: String
    let connection: ObjectIdentifier
    let generation: Int
    let key: PhoneGitKey
    let projectID: String
    let createdMs: UInt64
    let branch: String

    @MainActor static func current(_ test: NeedsYouTest, model: PhoneModel) -> Self? {
        guard let link = model.connection(ofRecord: test.recordID) else { return nil }
        return Self(
            test, hosts: model.hosts, connection: ObjectIdentifier(link),
            generation: model.modelListsConnection[test.recordID, default: 0])
    }

    @MainActor init?(_ test: NeedsYouTest, hosts: [PhoneHost], connection: ObjectIdentifier, generation: Int) {
        func unique<T>(_ rows: [T]) -> T? { rows.count == 1 ? rows.first : nil }
        guard !test.recordID.isEmpty, !test.workspaceID.isEmpty, !test.itemID.isEmpty, test.sending == nil,
            let host = unique(hosts.filter { $0.id == test.recordID }),
            host.state == .ready, host.row == nil, !host.catchingUp, let paired = host.record.firstHostID, !paired.isEmpty,
            !host.work.isChiefWorkspace(test.workspaceID),
            let space = unique(host.work.workspaces.filter { $0.workspaceID == test.workspaceID }),
            space.state == .ready, space.label == test.workspace,
            let progress = host.work.progress[test.workspaceID], progress.workspaceID == test.workspaceID,
            progress.updatedMs == test.progressMs,
            let item = unique(progress.tests.filter { $0.id == test.itemID }),
            item.title == test.title, NeedsYouValues.isOpen(item)
        else { return nil }
        hostID = paired
        self.connection = connection
        self.generation = generation
        key = PhoneGitKey(recordID: host.id, workspaceID: space.workspaceID)
        projectID = space.projectID
        createdMs = space.createdMs
        branch = space.branch
    }
}

struct NeedsYouProjectHeader: View {
    let test: NeedsYouTest
    let project: PhoneProject?
    let openWorkspace: (@MainActor () -> Void)?

    @ViewBuilder var body: some View {
        if let openWorkspace {
            Button(action: openWorkspace) { header }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel([test.workspace, test.project, test.machine.name].filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityHint("Opens the workspace")
        } else {
            header
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: N.labelGap) {
            HStack(spacing: N.laterGap) {
                Text(verbatim: test.workspace)
                    .phoneFont(N.linkSize, .medium)
                if openWorkspace != nil {
                    Image(systemName: "arrow.up.right").phoneFont(N.linkArrow, .medium)
                }
            }
            .foregroundStyle(openWorkspace == nil ? C.text : C.accent)
            HStack(spacing: N.laterGap) {
                if let project {
                    PhoneProjectBadge(face: project.face, size: N.headIcon)
                }
                if !test.project.isEmpty {
                    Text(verbatim: test.project).phoneFont(N.metaSize).foregroundStyle(C.mute)
                }
                PhoneMachineName(machine: test.machine, size: N.metaSize, dot: M.hostDotSmall, gap: N.laterGap, color: C.mute)
            }
        }
        .frame(minHeight: M.tap)
        .contentShape(Rectangle())
    }
}
