import Testing
@testable import BastionKit

private func a4541Work() -> WorkState {
    var work = WorkState()
    let project = BastionID.make(), space = BastionID.make()
    work.agents = AgentSamples.agents
    work.projects = [.with {
        $0.projectID = project
        $0.kind = .git
        $0.createdMs = 1
        $0.name = "Atlas"
    }]
    work.workspaces = [.with {
        $0.workspaceID = space
        $0.projectID = project
        $0.name = "Delta"
        $0.title = "Settings"
        $0.state = .ready
        $0.createdMs = 2
    }]
    work.chats = [.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = space
        $0.agent = "codex"
        $0.state = .idle
        $0.createdMs = 3
        $0.title = "Private discussion"
        $0.account = "Private alias"
    }]
    return work
}

@MainActor @Test func a4541_countsWorkspacesNotChatsAndLeadsWithTheRecordedFailure() {
    let mac = DashboardCheckMac(id: "home", name: "Home", checks: ["codex": .missing])
    var work = a4541Work()
    var extra = work.chats[0]
    extra.chatID = BastionID.make()
    work.chats.append(extra)
    let one = mac.withWorkspaceWarnings(in: work)
    #expect(one.workspaceWarnings == ["codex": "Home · Atlas › Settings has a chat assigned to Codex."])

    var space = work.workspaces[0]
    space.workspaceID = BastionID.make()
    space.title = "Reports"
    work.workspaces.append(space)
    extra.workspaceID = space.workspaceID
    extra.chatID = BastionID.make()
    extra.lastSeq = 1
    extra.activeMs = 5
    extra.lastTurn.seq = 1
    extra.lastTurn.completedMs = 4
    extra.lastTurn.status = .failed
    work.chats.append(extra)
    let two = one.withWorkspaceWarnings(in: work)
    #expect(two.workspaceWarnings == ["codex": "Home · Atlas › Reports and 1 more have a chat assigned to Codex."])
    work.chats.removeAll()
    #expect(two.withWorkspaceWarnings(in: work).workspaceWarnings.isEmpty)
}

@MainActor @Test func a4541_untrustedLabelsAndUnknownChecksNeverSuggestAProjectProblem() {
    var work = a4541Work()
    work.projects[0].name = "/private/project"
    work.workspaces[0].title = "Somebody@example.invalid"
    work.workspaces[0].name = "Hidden\u{202E}text"
    let mac = DashboardCheckMac(id: "home", name: "Home", checks: ["codex": .missing])
    #expect(mac.withWorkspaceWarnings(in: work).workspaceWarnings["codex"] == "Home · An open workspace has a chat assigned to Codex.")
    for check in [DashboardAgentCheck.unchecked, .unknown, .unregistered, .ambiguous, .found(version: nil, login: .loggedOut)] {
        let other = DashboardCheckMac(id: "home", name: "Home", checks: ["codex": check])
        #expect(other.withWorkspaceWarnings(in: work).workspaceWarnings.isEmpty)
    }
}

@MainActor @Test func a4541_ambiguousClosedChiefOrStaleReferencesAreExcluded() {
    let mac = DashboardCheckMac(id: "home", name: "Home", checks: ["codex": .missing, "codex-local": .missing])
    let original = a4541Work()
    let changes: [(inout WorkState) -> Void] = [
        { $0.projects.append(original.projects[0]) },
        { $0.workspaces.append(original.workspaces[0]) },
        { $0.chats.append(original.chats[0]) },
        { $0.agents += original.agents },
        { $0.agents.removeAll() },
        { $0.chats[0].agent = "codex-local" },
        { $0.chats[0].state = .UNRECOGNIZED(89) },
        { $0.workspaces[0].state = .archived },
        { $0.workspaces[0].archivedMs = 8 },
        { $0.workspaces[0].movedToHostID = BastionID.make() },
        { $0.workspaces[0].createdMs = 4 },
        { $0.workspaces[0].chiefThreadID = BastionID.make() },
        { $0.projects[0].chief = true },
        { $0.projects[0].createdMs = 9 },
        { $0.chats[0].workspaceID = BastionID.make() },
    ]
    for change in changes {
        var work = original
        change(&work)
        #expect(mac.withWorkspaceWarnings(in: work).workspaceWarnings.isEmpty)
    }
}
