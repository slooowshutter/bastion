import BastionKit
@testable import BastionMacUI
import Testing

@MainActor
private func agentTree(_ pairs: [(id: String, parent: String, workspace: String)]) throws -> DashboardState {
    var work = WorkState()
    let chip = try #require(try Fixture.shellModel().hosts.first)
    work.projects = [.with { $0.projectID = "app"; $0.name = "App"; $0.kind = .git }]
    work.workspaces = Set(pairs.map(\.workspace)).sorted().map { id in
        .with { $0.projectID = "app"; $0.workspaceID = id; $0.name = id; $0.state = .ready }
    }
    work.chats = pairs.map { entry in
        .with {
            $0.chatID = entry.id
            $0.title = entry.id
            $0.parentChatID = entry.parent
            $0.workspaceID = entry.workspace
        }
    }
    let dots = pairs.map {
        ChatDotInfo(id: $0.id, workspaceID: $0.workspace, workspaceName: $0.workspace, chatTitle: $0.id,
                    dot: $0.id == "test" ? .working : .idle)
    }
    return DashboardState.make(hosts: [WorkHost(chip: chip, work: work)], dots: dots)
}

@MainActor @Test func a3104_grandchildFollowsCallerRegardlessOfRailOrder() throws {
    let state = try agentTree([("test", "build", "app"), ("lead", "", "app"), ("build", "lead", "app"), ("review", "lead", "app")])
    let rows = AgentsData.tree(state, folded: AgentsData.foldedAtFirst(state))
    #expect(rows.map(\.id) == ["lead", "build", "test", "review"])
    #expect(rows.map(\.childCount) == [2, 1, 0, 0])
    #expect(rows.map(\.branches) == [[], [true], [true, false], [false]])
    #expect(state.all.count == 4 && state.running.map(\.id) == ["test"])
    #expect(AgentsData.lead(of: "test", in: state)?.id == "lead")
}

@MainActor @Test func a3104_foldingAndRevealingDoNotOpenSiblings() throws {
    let state = try agentTree([("a", "", "app"), ("b", "a", "app"), ("c", "a", "app"), ("d", "b", "app"), ("e", "c", "app")])
    #expect(AgentsData.tree(state, folded: ["b"]).map(\.id) == ["a", "b", "c", "e"])
    let opened = AgentsData.revealing("d", in: state, folded: ["a", "b", "c"])
    #expect(opened == ["c"])
    #expect(AgentsData.tree(state, folded: opened).map(\.id) == ["a", "b", "d", "c"])
}

@MainActor @Test func a3104_aBrokenParentNeverLosesAChatOrCrossesWorkspaces() throws {
    let state = try agentTree([("a", "b", "app"), ("b", "c", "app"), ("c", "a", "app"),
                              ("d", "missing", "app"), ("e", "d", "second"), ("f", "f", "second")])
    let rows = AgentsData.tree(state, folded: [])
    #expect(rows.map(\.id).sorted() == ["a", "b", "c", "d", "e", "f"])
    #expect(state.leads.map(\.id) == ["a", "d", "e", "f"])
}
