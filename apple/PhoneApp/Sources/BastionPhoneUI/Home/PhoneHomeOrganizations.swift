import BastionKit
import SwiftUI

/// One snapshot of the Projects picker. IDs are local to the Mac, even if
/// two Macs have the same default Personal organization.
struct PhoneHomeOrganizations: Equatable, Sendable {
    struct ID: Hashable, Sendable {
        let record: String
        let pairing: String?
        let organization: String
        let created: UInt64
    }

    struct Choice: Identifiable, Equatable, Sendable {
        let id: ID
        let name: String
        let machine: String
        let accounts: [String]
        let online: Bool
        var firstClaude: String?
        var repositories = 0
        var folders = 0
        var workspaces = 0

        var summary: String {
            let repos = repositories == 1 ? "1 repository" : "\(repositories) repositories"
            let files = folders == 0 ? "" : folders == 1 ? " · 1 folder" : " · \(folders) folders"
            let spaces = workspaces == 1 ? "1 workspace" : "\(workspaces) workspaces"
            return "\(repos)\(files) · \(spaces)"
        }
    }

    struct Project: Equatable, Sendable {
        let owner: ID?
        let created: UInt64
        let label: String
        let machine: String
        let online: Bool
        var verifiedName: String?
    }

    private(set) var choices: [Choice] = []
    private var projects: [String: [String: Project]] = [:]
    private var pairings: [String: String] = [:]

    subscript(_ project: PhoneProject) -> Project? { projects[project.recordID]?[project.projectID] }

    /// Keep a selected repository tied to its owner and pairing, even when
    /// All is selected. Going offline changes its label but not its identity.
    struct Repository: Hashable {
        let id: String
        let pairing: String?
        let owner: ID?
        let created: UInt64?
    }

    func repository(_ project: PhoneProject) -> Repository {
        let known = self[project]
        return Repository(id: project.id, pairing: pairings[project.recordID], owner: known?.owner, created: known?.created)
    }

    init(_ hosts: [PhoneHost] = [], rows: [PhoneDrawerRow] = []) {
        let sources = Dictionary(grouping: hosts, by: \.id)
        let labels = Self.labels(hosts.map(\.record.name), fallback: "Mac")
        let byHost = Dictionary(grouping: rows, by: \.recordID)
        for (host, machine) in zip(hosts, labels) where !host.id.isEmpty && sources[host.id]?.count == 1 {
            let work = host.work
            let pairing = host.record.firstHostID
            pairings[host.id] = pairing
            let online = pairing?.isEmpty == false && PhoneMachineRow.link(of: host) == .connected && !host.catchingUp
            let verified = online && host.host.epoch != nil && !host.record.deviceID.isEmpty
                && pairing?.contains(where: \.isWhitespace) == false
                && hosts.count(where: { $0.record.firstHostID == pairing }) == 1
                && OrganizationAccounts.display(host.record.name) == machine
                && hosts.count(where: { $0.record.name.lowercased() == machine.lowercased() }) == 1
            let owners = Dictionary(grouping: work.organizations, by: \.organizationID)
            let names = Self.labels(work.organizations.map(\.name), fallback: "Organization")
            var positions: [String: Int] = [:]
            for (org, name) in zip(work.organizations, names) {
                let key = org.organizationID
                guard !key.isEmpty, owners[key]?.count == 1 else { continue }
                positions[key] = choices.count
                choices.append(Choice(
                    id: ID(record: host.id, pairing: pairing, organization: key, created: org.createdMs),
                    name: name, machine: machine, accounts: online ? OrganizationAccounts.names(org, in: work) : [], online: online,
                    firstClaude: verified ? Self.firstClaude(org, in: work) : nil))
            }
            let known = Dictionary(grouping: work.projects, by: \.projectID)
            let workspaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
            let listed = (byHost[host.id] ?? []).filter { row in
                !row.workspace.id.isEmpty && workspaces[row.workspace.id]?.count == 1
                    && workspaces[row.workspace.id]?.first?.projectID == row.projectID
            }
            let spaces = Dictionary(grouping: listed, by: \.projectID)
            for project in work.projects where !project.chief && project.projectID != work.chief.home?.projectID
                && !project.projectID.isEmpty && known[project.projectID]?.count == 1 {
                let index = positions[project.organizationID]
                let folder = project.kind == .folder
                let git = project.kind == .git
                let repository = online && git ? GitHubOrigin.repository(project.originURL) : nil
                projects[host.id, default: [:]][project.projectID] = Project(
                    owner: index.map { choices[$0].id }, created: project.createdMs,
                    label: repository ?? (folder ? "Folder" : git ? "Repository" : "Project"), machine: machine, online: online,
                    verifiedName: verified && BastionID.isValid(project.projectID) && (folder || git)
                        ? OrganizationAccounts.display(project.name) : nil)
                if let index {
                    if folder { choices[index].folders += 1 }
                    if git { choices[index].repositories += 1 }
                    choices[index].workspaces += Set((spaces[project.projectID] ?? []).map(\.workspace.id)).count
                }
            }
        }
    }

    /// Recheck the assignment at the same tap as the workspace and chat.
    func current(_ row: PhoneDrawerRow, in hosts: [PhoneHost]) -> Bool {
        let matches = hosts.filter { $0.id == row.recordID }
        guard matches.count == 1, let host = matches.first, pairings[row.recordID] == host.record.firstHostID,
              host.work.workspaces.filter({ $0.workspaceID == row.workspace.id }).count == 1 else { return false }
        let latest = host.work.projects.filter { $0.projectID == row.projectID }
        guard let before = projects[row.recordID]?[row.projectID] else { return latest.isEmpty }
        guard let now = Self([host]).projects[row.recordID]?[row.projectID], before.online == now.online else { return false }
        return before.owner == now.owner && before.created == now.created && before.label == now.label
    }

    /// Number collisions for people without exposing record or device IDs.
    private static func labels(_ names: [String], fallback: String) -> [String] {
        let names = names.map {
            let value = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty || value.contains("/") || value.rangeOfCharacter(from: .controlCharacters) != nil ? fallback : value
        }
        let matches = Dictionary(grouping: names, by: { $0.lowercased() })
        var seen: [String: Int] = [:]
        return names.map { name in
            let key = name.lowercased()
            seen[key, default: 0] += 1
            return matches[key]?.count == 1 ? name : "\(name) (\(seen[key, default: 0]))"
        }
    }
}

struct PhoneHomeOrganizationPicker: View {
    let choices: [PhoneHomeOrganizations.Choice]
    @Binding var selection: PhoneHomeOrganizations.ID?
    var agents: String?
    var searchingProjects = false

    var body: some View {
        Section("Organizations") {
            ScrollView(.horizontal) {
                HStack {
                    item(nil, id: "all")
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        item(choice, id: "organization.\(index)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            if let agents {
                Text(verbatim: agents)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("agents.summary")
            } else if !searchingProjects, let choice = choices.first(where: { $0.id == selection }) {
                VStack(alignment: .leading, spacing: PhoneTheme.Drawer.rowInset) {
                    Text(verbatim: choice.name + " · " + choice.machine).font(.headline)
                    if !choice.online {
                        Label("Last known projects", systemImage: "clock").foregroundStyle(.secondary)
                    }
                    Text(verbatim: choice.summary)
                    ForEach(choice.accounts, id: \.self) { account in
                        Label { Text(verbatim: account) } icon: { Image(systemName: "person.crop.circle") }
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("projects.organization.summary")
            }
        }
    }

    private func item(_ choice: PhoneHomeOrganizations.Choice?, id: String) -> some View {
        let selected = selection == choice?.id
        let name = choice?.name ?? "All projects"
        let summary = choice.map { $0.online ? $0.summary : "Last known · " + $0.summary } ?? ""
        return Button {
            selection = choice?.id
        } label: {
            VStack(alignment: .leading) {
                Text(verbatim: name).font(.subheadline.weight(.medium))
                if let choice {
                    Text(verbatim: choice.machine).font(.caption).foregroundStyle(.secondary)
                    if !searchingProjects {
                        Text(verbatim: summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, PhoneTheme.Home.gap)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .background(selected ? PhoneTheme.Color.accentSoft : PhoneTheme.Color.sunk, in: RoundedRectangle(cornerRadius: PhoneTheme.Drawer.rowRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: choice.map { name + ", " + $0.machine } ?? name))
        .accessibilityValue(Text(verbatim: summary))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("projects." + id)
    }
}
