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
                projects[id] = AgentsProject(id: id, name: name, machine: machine, face: ProjectFace.of(project))
            }
        }
        return projects
    }

    private static func label(_ name: String, id: String, count: Int?) -> String {
        if name.isEmpty { return id }
        return count == 1 ? name : "\(name) (\(id))"
    }

    /// The projects that have agents, once each, in rail order.
    static func choices(in state: DashboardState) -> [AgentsProject] {
        var seen = Set<ID>()
        return state.leads.compactMap { lead in
            guard let project = lead.project, seen.insert(project.id).inserted else { return nil }
            return project
        }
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
        Menu {
            Picker("Project", selection: Binding(get: { link.projectID }, set: { link.focus($0) })) {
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
