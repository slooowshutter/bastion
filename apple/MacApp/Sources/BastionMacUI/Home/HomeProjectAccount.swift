import BastionKit

extension HomeProjectSummary {
    var activeCount: String {
        guard !unavailable, !rows.isEmpty else { return "" }
        return rows.count == 1 ? "1 active workspace" : "\(rows.count) active workspaces"
    }

    @MainActor func firstClaude(in model: DashboardModel, work: NeedsYouWork) -> String? {
        guard !model.isFixture, let app = model.registeredApp(), model.owner?.work === app.work,
              let mac = LiveMachineTarget.resolve(id.hostID, in: app), app.work.isConnected(id.hostID),
              let live = app.hosts[id.hostID], live.state.epoch != nil else { return nil }
        let hosts = work.source.hosts()
        guard let host = hosts.first(where: { $0.chip.id == id.hostID }),
              host.chip.name.utf8.elementsEqual(mac.record.name.utf8), host.work == live.work else { return nil }
        return firstClaude(hosts: hosts, machines: work.source.machines())
    }

    /// Only the first Claude slot is meaningful here. A missing or unreadable
    /// first choice must never promote a later account on screen.
    @MainActor func firstClaude(hosts: [WorkHost], machines: [NeedsYouMachine]) -> String? {
        guard !unavailable, !ambiguous, projectKind == .git || projectKind == .folder,
              let key = organizationKey, key.hostID == id.hostID, key.organizationID == organizationID,
              let host = hosts.first(where: { $0.chip.id.utf8.elementsEqual(id.hostID.utf8) }),
              OrganizationAccounts.display(host.chip.name) == host.chip.name,
              hosts.count(where: { $0.chip.name.lowercased() == host.chip.name.lowercased() }) == 1,
              machines.filter({ $0.id == id.hostID }) == [
                NeedsYouMachine(id: id.hostID, name: host.chip.name, needsUpdate: false, reason: "")
              ],
              BastionID.isValid(id.projectID), AgentsProject.ordered(hosts).contains(project),
              let record = host.work.projects.first(where: { $0.projectID == id.projectID }),
              record.createdMs == createdMs, record.kind == projectKind, record.organizationID == organizationID,
              let owner = host.work.organizations.first(where: { $0.organizationID == organizationID }),
              owner.name.utf8.elementsEqual(organization.utf8),
              let first = owner.accounts.first(where: { $0.agent == AgentKinds.claude.id }),
              !ToolCallText.sensitive(first.name),
              OrganizationAccounts.claudeOwner(of: first.name, in: host.work.organizations) == owner
        else { return nil }
        return first.name
    }
}
