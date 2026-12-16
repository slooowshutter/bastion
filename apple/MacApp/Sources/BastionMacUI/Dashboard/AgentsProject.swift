import BastionKit
import SwiftUI

/// A project ID belongs to one machine. Names can change while the menu is open.
struct AgentsProject: Equatable, Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let hostID: String
        let projectID: String
    }

    let id: ID
    let name: String
    let machine: String
    var face: ProjectFace? = nil
    var createdMs: UInt64 = 0
    var title: String { "\(name) · \(machine)" }

    @MainActor static func byID(_ hosts: [WorkHost]) -> [ID: AgentsProject] {
        let machines = Dictionary(grouping: hosts, by: \.chip.name)
        var projects: [ID: AgentsProject] = [:]
        for host in hosts {
            let chip = host.chip
            let machine = label(chip.name, id: chip.id, count: machines[chip.name]?.count)
            let visible = WorkController.withoutChief(host.work).projects
            let names = Dictionary(grouping: visible, by: \.name)
            for project in visible where !project.projectID.isEmpty {
                let id = ID(hostID: chip.id, projectID: project.projectID)
                let name = label(project.name, id: project.projectID, count: names[project.name]?.count)
                projects[id] = AgentsProject(id: id, name: name, machine: machine,
                                             face: ProjectFace.of(project), createdMs: project.createdMs)
            }
        }
        return projects
    }

    private static func label(_ name: String, id: String, count: Int?) -> String {
        if name.isEmpty { return id }
        return count == 1 ? name : "\(name) (\(id))"
    }

    private static func valid(_ text: String, id: Bool = false) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !text.unicodeScalars.contains {
                $0.properties.generalCategory == .control || $0.properties.isBidiControl || (id && $0.properties.isWhitespace)
            }
    }

    /// A workspace may have several lead chats. Only count a complete, filtered snapshot.
    static func workspaceCount(for selected: ID?, in state: DashboardState) -> Int? {
        guard let selected, valid(selected.hostID, id: true), valid(selected.projectID, id: true) else { return nil }
        func matches(_ project: AgentsProject) -> Bool {
            project.id.hostID.utf8.elementsEqual(selected.hostID.utf8) &&
                project.id.projectID.utf8.elementsEqual(selected.projectID.utf8)
        }
        var workspaces = Set<Data>()
        for lead in state.leads where !lead.isChief && lead.parentID == nil {
            guard let project = lead.project, matches(project),
                  lead.hostID.utf8.elementsEqual(selected.hostID.utf8),
                  valid(lead.id, id: true), valid(lead.workspaceID, id: true) else { return nil }
            workspaces.insert(Data(lead.workspaceID.utf8))
        }
        if workspaces.isEmpty {
            return state.emptyProjects.contains(where: matches) ? 0 : nil
        }
        return workspaces.count
    }

    /// Only unique projects on unique machines are safe to select. Other
    /// pages can still use byID to explain why an entry is unavailable.
    @MainActor static func ordered(_ hosts: [WorkHost]) -> [AgentsProject] {
        let machines = Dictionary(grouping: hosts, by: \.chip.id)
        let labels = byID(hosts)
        var result: [AgentsProject] = []
        for host in hosts {
            let chip = host.chip
            guard machines[chip.id]?.count == 1, valid(chip.id, id: true), valid(chip.name) else { continue }
            let records = Dictionary(grouping: host.work.projects, by: \.projectID)
            for record in host.work.projects {
                let id = ID(hostID: chip.id, projectID: record.projectID)
                guard records[id.projectID]?.count == 1, valid(id.projectID, id: true), valid(record.name),
                      let project = labels[id] else { continue }
                result.append(project)
            }
        }
        return result
    }

    /// Leads keep rail order. Remaining projects follow in host and project order.
    static func choices(in state: DashboardState) -> [AgentsProject] {
        var seen = Set<ID>()
        return (state.leads.compactMap(\.project) + state.emptyProjects).filter { seen.insert($0.id).inserted }
    }

    @MainActor var mark: some View {
        Image(nsImage: ProjectIconRender.image(of: face ?? ProjectFace.letter(of: name), side: SidebarMetrics.glyph))
            .accessibilityHidden(true)
    }
}

struct AgentsProjectPicker: View {
    let projects: [AgentsProject]
    @ObservedObject var link: AgentsLink
    let look: DashboardLook

    var body: some View {
        let picked = projects.first { $0.id == link.projectID }
        let title = picked?.title ?? "All projects"
        let select = link.projectPicker(projects)
        Menu {
            Picker("Project", selection: Binding(get: { link.projectID }, set: { select($0) })) {
                Text("All projects").tag(AgentsProject.ID?.none)
                ForEach(projects) { project in
                    Label { Text(project.title) } icon: { project.mark }.tag(Optional(project.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                if let picked { picked.mark } else { Image(systemName: "square.grid.2x2").foregroundStyle(look.muted) }
                Text(title).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.muted)
            }
            .foregroundStyle(look.body)
            .padding(.horizontal, 8)
            .frame(height: DashboardMetrics.filterHeight)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(look.hairline))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(title)
        .accessibilityLabel("Project")
        .accessibilityValue(title)
        .accessibilityIdentifier("dashboard.agents.project")
    }
}
