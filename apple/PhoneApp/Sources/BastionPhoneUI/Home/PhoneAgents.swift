import BastionKit
import SwiftUI

extension PhoneRoot {
    /// Unlike the picker for creating workspaces this includes folders, offline Macs and empty projects.
    static func dashboardProjects(_ hosts: [PhoneHost]) -> [PhoneProject] {
        hosts.flatMap { host in
            host.work.projects.filter { !$0.chief }.map {
                PhoneProject(recordID: host.id, projectID: $0.projectID, name: $0.name, machine: machine(of: host.record))
            }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The chat can move or disappear while a sheet is being dismissed. Never substitute a different chat.
    static func canOpenAgent(_ row: PhoneDrawerRow, chatID: String?, in hosts: [PhoneHost]) -> Bool {
        guard let host = hosts.first(where: { $0.id == row.recordID }),
              holds(host, workspaceID: row.workspace.id), !host.work.isChiefWorkspace(row.workspace.id)
        else { return false }
        guard let chatID else { return true }
        return !chatID.isEmpty && host.work.chats.contains { $0.workspaceID == row.workspace.id && $0.chatID == chatID }
    }
}

enum PhoneAgentsPage: String, CaseIterable, Identifiable {
    case agents = "Agents", projects = "Projects"
    var id: Self { self }
}

struct PhoneAgentsFilter {
    var projectID: String?
    var state: PhoneAgentState?
    var query = ""

    struct Group: Identifiable {
        let project: PhoneProject
        let rows: [PhoneDrawerRow]
        var id: String { project.id }
        var agentCount: Int { rows.reduce(0) { $0 + $1.chats.count } }
    }

    func groups(rows: [PhoneDrawerRow], projects: [PhoneProject], page: PhoneAgentsPage) -> [Group] {
        var all = projects
        var known = Set(projects.map(\.id))
        var byProject: [String: [PhoneDrawerRow]] = [:]
        for row in rows {
            let project = PhoneProject(recordID: row.recordID, projectID: row.projectID, name: "Other workspaces", machine: row.workspace.machine)
            if known.insert(project.id).inserted { all.append(project) }
            byProject[project.id, default: []].append(row)
        }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ name: String) -> Bool { search.isEmpty || name.localizedStandardContains(search) }
        return all.compactMap { project in
            guard projectID == nil || project.id == projectID else { return nil }
            let workspaces = byProject[project.id] ?? []
            let projectMatch = matches(project.name) || matches(project.machine.name)
            if page == .projects {
                guard projectMatch || workspaces.contains(where: { matches($0.workspace.name) || matches($0.workspace.branch) }) else { return nil }
                return Group(project: project, rows: workspaces)
            }
            let results = workspaces.compactMap { row -> PhoneDrawerRow? in
                let full = projectMatch || matches(row.workspace.name) || matches(row.workspace.branch)
                var result = row
                result.chats = row.chats.filter { chat in
                    (state == nil || chat.state == state) && (full || matches(chat.title) || matches(chat.agent))
                }
                return result.chats.isEmpty ? nil : result
            }
            return results.isEmpty ? nil : Group(project: project, rows: results)
        }
    }
}

struct PhoneAgentsScreen: View {
    let home: PhoneHomeValues
    @State var page: PhoneAgentsPage
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool
    @State private var filter = PhoneAgentsFilter()
    @State private var unavailable = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let groups = filter.groups(rows: home.rows, projects: home.projects, page: page)
        NavigationStack {
            List {
                if home.waiting?.stale == true {
                    Label(home.summary, systemImage: "clock").font(.footnote).foregroundStyle(.secondary)
                }
                if page == .agents { filters }
                if groups.isEmpty {
                    ContentUnavailableView {
                        Label("No matching " + page.rawValue.lowercased(), systemImage: "magnifyingglass")
                    } actions: {
                        if filter.projectID != nil || filter.state != nil || !filter.query.isEmpty {
                            Button("Clear filters") { filter = PhoneAgentsFilter() }
                        }
                    }
                }
                ForEach(groups) { group in
                    Section {
                        if page == .projects {
                            Button {
                                filter = PhoneAgentsFilter(projectID: group.id)
                                page = .agents
                            } label: {
                                Label(group.agentCount == 1 ? "1 agent" : "\(group.agentCount) agents", systemImage: "person.2")
                            }
                            .disabled(group.agentCount == 0)
                            .accessibilityIdentifier("project.agents." + group.id)
                        }
                        ForEach(group.rows) { row in
                            if page == .projects {
                                workspace(row)
                            } else {
                                ForEach(row.chats) { chat in
                                    agent(chat, in: row)
                                }
                            }
                        }
                    } header: {
                        Text(group.project.name + " · " + group.project.machine.name).textCase(nil)
                    }
                }
            }
            .navigationTitle(page.rawValue)
            .searchable(text: $filter.query, prompt: page == .agents ? "Find an agent or workspace" : "Find a project or workspace")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(page == .projects ? "Agents" : "Projects") {
                        filter = PhoneAgentsFilter()
                        page = page == .projects ? .agents : .projects
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("This workspace or chat is no longer available.", isPresented: $unavailable) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private var filters: some View {
        Section {
            Picker("State", selection: $filter.state) {
                Text("All").tag(PhoneAgentState?.none)
                ForEach(PhoneAgentState.allCases, id: \.self) { state in
                    Text(state.spoken).tag(Optional(state))
                }
            }
            .accessibilityIdentifier("agents.state")
            if !home.projects.isEmpty || filter.projectID != nil {
                Picker("Project", selection: $filter.projectID) {
                    Text("All").tag(String?.none)
                    ForEach(home.projects) { project in
                        Text(project.name + " · " + project.machine.name).tag(Optional(project.id))
                    }
                    if let id = filter.projectID, !home.projects.contains(where: { $0.id == id }) {
                        Text("Other workspaces").tag(Optional(id))
                    }
                }
                .accessibilityIdentifier("agents.project")
            }
        }
        .pickerStyle(.menu)
    }

    private func workspace(_ row: PhoneDrawerRow) -> some View {
        Button {
            select(row, chatID: nil)
        } label: {
            VStack(alignment: .leading) {
                Text(row.workspace.name).font(.headline)
                if !row.workspace.branch.isEmpty { Text(row.workspace.branch).font(.subheadline) }
                Text(row.workspace.detail).foregroundStyle(.secondary).font(.footnote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("project.workspace." + row.id)
    }

    private func agent(_ chat: PhoneDrawerChat, in row: PhoneDrawerRow) -> some View {
        Button {
            select(row, chatID: chat.id)
        } label: {
            VStack(alignment: .leading) {
                Text(chat.title).font(.headline)
                Text([chat.agent, row.workspace.name].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline)
                if let title = home.parentTitle(of: chat, in: row) {
                    Label(title, systemImage: "arrow.turn.down.right")
                        .accessibilityLabel("Started by " + title)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Circle().fill(chat.state.color).frame(width: PhoneTheme.Drawer.chatDot, height: PhoneTheme.Drawer.chatDot)
                    Text(chat.state.spoken)
                    Spacer()
                    Text(chat.age).foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agent." + row.id + "." + chat.id)
    }

    private func select(_ row: PhoneDrawerRow, chatID: String?) {
        if open(row, chatID) { dismiss() } else { unavailable = true }
    }
}

extension PhoneHomeValues {
    func parentTitle(of chat: PhoneDrawerChat, in row: PhoneDrawerRow) -> String? {
        guard !chat.parentID.isEmpty, chat.parentID != chat.id else { return nil }
        return rows.first { $0.recordID == row.recordID && $0.workspace.id == row.workspace.id }?
            .chats.first { $0.id == chat.parentID }?.title
    }
}
