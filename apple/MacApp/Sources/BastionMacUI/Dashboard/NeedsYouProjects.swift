import BastionKit
import SwiftUI

/// A host owns its project IDs and workspace IDs. Display names never establish a link.
struct NeedsYouProjects {
    let choices: [AgentsProject]
    private var links: [ReviewController.Key: AgentsProject.ID] = [:]

    @MainActor init(_ hosts: [WorkHost]) {
        let projects = AgentsProject.byID(hosts)
        var ordered: [AgentsProject] = []
        var seen = Set<AgentsProject.ID>()
        for host in hosts where !host.chip.id.isEmpty {
            let work = WorkController.withoutChief(host.work)
            for record in work.projects {
                let key = AgentsProject.ID(hostID: host.chip.id, projectID: record.projectID)
                if let project = projects[key], seen.insert(key).inserted { ordered.append(project) }
            }
            for workspace in work.workspaces where !workspace.workspaceID.isEmpty && NeedsYouWorkState.counts(workspace) {
                let project = AgentsProject.ID(hostID: host.chip.id, projectID: workspace.projectID)
                if projects[project] != nil {
                    links[.init(hostID: host.chip.id, workspaceID: workspace.workspaceID)] = project
                }
            }
        }
        choices = ordered
    }

    func project(of entry: NeedsYouEntry) -> AgentsProject.ID? {
        switch entry {
        case .agent(let item):
            links[.init(hostID: item.agent.hostID, workspaceID: item.agent.workspaceID)]
        case .test(let test):
            links[.init(hostID: test.hostID, workspaceID: test.workspaceID)]
        case .todo(let todo):
            if case .setup(let workspaceID, _) = todo.kind {
                links[.init(hostID: todo.hostID, workspaceID: workspaceID)]
            } else {
                nil
            }
        case .chief(let chief):
            links[.init(hostID: chief.hostID, workspaceID: chief.item.workspaceID)]
        }
    }

    func filter(_ entries: [NeedsYouEntry], projectID: AgentsProject.ID?, kind: HomeNeedKind?) -> NeedsYouFilter {
        guard let projectID, choices.contains(where: { $0.id == projectID }) else { return NeedsYouFilter(entries, kind: kind) }
        return NeedsYouFilter(entries.filter { project(of: $0) == projectID }, kind: kind)
    }
}

extension DashboardModel {
    private func setNeedsYouProject(_ id: AgentsProject.ID?) {
        guard id != needsYou.projectID else { return }
        objectWillChange.send()
        needsYou.projectID = id
        needsYou.refusal = nil
        // The visible card can change before SwiftUI removes the previous buttons.
        restartNeedsYouDelays()
    }

    /// The menu can outlive a host update. Recheck the selected identity against
    /// the in-memory hosts, and let the Sidebar accept only its own projects.
    func focusNeedsYouProject(_ id: AgentsProject.ID?, work: NeedsYouWork) {
        let live = NeedsYouProjects(work.source.hosts())
        guard id == nil || live.choices.contains(where: { $0.id == id }) else {
            syncNeedsYouProject(live)
            return
        }
        if let sidebar = needsYou.sidebar(), let hostID = sidebar.hostID, id == nil || id?.hostID == hostID {
            sidebar.filterProject(id?.projectID, on: hostID)
        }
        setNeedsYouProject(id)
    }

    /// Keep a Dashboard-only focus on another Mac until the Sidebar actually changes.
    func syncNeedsYouProject(_ projects: NeedsYouProjects, fromSidebar: Bool = false) {
        let sidebar = needsYou.sidebar()
        let current = projects.choices.first {
            $0.id.hostID == sidebar?.hostID && $0.id.projectID == sidebar?.projectID
        }?.id
        let previous = needsYou.sidebarProjectID
        needsYou.sidebarProjectID = current
        if let selected = needsYou.projectID, !projects.choices.contains(where: { $0.id == selected }) {
            setNeedsYouProject(nil)
        }
        guard fromSidebar || current != previous else { return }
        if let current {
            setNeedsYouProject(current)
        } else if fromSidebar || needsYou.projectID == previous {
            setNeedsYouProject(nil)
        }
    }

    func followNeedsYouProject(_ work: NeedsYouWork) {
        if let sidebar = needsYou.sidebar() {
            sidebar.onProjectChange = { [weak self, weak sidebar, weak work] in
                guard let self, let sidebar, let work, needsYou.sidebar() === sidebar else { return }
                syncNeedsYouProject(NeedsYouProjects(work.source.hosts()), fromSidebar: true)
            }
        }
        syncNeedsYouProject(NeedsYouProjects(work.source.hosts()))
    }

    /// Home can show several questions at once. Check this question's live link
    /// independently of the row pinned on the full page.
    func homeChiefProjectAllows(_ chief: NeedsYouChief, work: NeedsYouWork) -> Bool {
        guard let id = needsYou.projectID else { return true }
        guard chief.hostID.utf8.elementsEqual(id.hostID.utf8), chief.opensWorkspace,
              let target = chief.current, target.projectID == id.projectID,
              let app = work.source.testApp?(), registeredApp() === app,
              NeedsYouCurrentChief(chief, in: app) == target,
              let state = app.hosts[id.hostID]?.work,
              state.workspaces.count(where: { $0.workspaceID == chief.item.workspaceID }) == 1 else { return false }
        let hosts = work.source.hosts().filter { $0.chip.id == id.hostID }
        return hosts.count == 1 && NeedsYouProjects(hosts).project(of: .chief(chief)) == id
    }

    /// A workspace can move or disappear while its old card is still drawn.
    func needsYouProjectAllows(_ key: String) -> Bool {
        guard let id = needsYou.projectID else { return true }
        if let shown = needsYou.shown[key], shown.workPage == .overview, case .chief(let card) = shown.card {
            guard let work = NeedsYouWork.of(self), card.key == key,
                  let chief = work.state.chief.first(where: { $0.id == key }), chief.card == card else { return false }
            return homeChiefProjectAllows(chief, work: work)
        }
        guard let work = NeedsYouWork.of(self), let picked = needsYou.picked,
              let entry = NeedsYouEntry.all(model: self, work: work).first(where: { $0.id == picked }) else { return false }
        let frontKey: String? = if case .agent(let item) = entry { item.frontKey } else { entry.id }
        return frontKey == key && NeedsYouProjects(work.source.hosts()).project(of: entry) == id
    }
}

struct NeedsYouProjectPicker: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let projects: [AgentsProject]

    var body: some View {
        let selected = projects.first { $0.id == model.needsYou.projectID }
        let title = selected?.title ?? "All projects"
        let look = model.look
        Menu {
            Picker("Project", selection: Binding(
                get: { model.needsYou.projectID }, set: { model.focusNeedsYouProject($0, work: work) }
            )) {
                Text("All projects").tag(AgentsProject.ID?.none)
                ForEach(projects) { project in
                    Label { Text(verbatim: project.title) } icon: { project.mark }.tag(Optional(project.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                if let selected { selected.mark }
                else { Image(systemName: "square.grid.2x2").foregroundStyle(look.muted) }
                Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.muted)
            }
            .foregroundStyle(look.body)
            .padding(.horizontal, 8)
            .frame(height: DashboardMetrics.filterHeight)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(look.hairline))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help(title).accessibilityLabel("Filter Needs you by project").accessibilityValue(title)
        .accessibilityIdentifier("needs-you.project")
    }
}
