import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4565_unknownAndVerifiedCountsKeepTheBranchAction() throws {
    var state = AppStatusState()
    var actions = AppStatusActions.none
    var opened: [DrawerKind] = []
    actions.showDrawer = { opened.append($0) }
    #expect(AppStatusWords.branch(state, actions) == nil)
    state.branch = "work"
    let cases: [(Int?, String, String?)] = [
        (nil, "push status unavailable", nil),
        (0, "every commit pushed", nil),
        (1, "1 commit not pushed yet", "1 to push"),
        (9, "9 commits not pushed yet", "9 to push")
    ]
    for (count, status, detail) in cases {
        state.unpushed = count
        let item = try #require(AppStatusWords.branch(state, actions))
        #expect(item.text == "work")
        #expect(item.detail == detail)
        #expect(item.tooltip == "On work, \(status)")
        item.click?(NSView())
    }
    #expect(opened == [.changes, .changes, .changes, .changes])
}

@MainActor @Test func a4565_pushStatusFollowsTheExactLiveWorkspaceAndBranch() async throws {
    let first = BastionID.make(), second = BastionID.make(), project = BastionID.make()
    let snapshot = BNHostSnapshot.with { state in
        state.projects = [.with {
            $0.projectID = project
            $0.name = "Notes"
            $0.kind = .git
            $0.createdMs = 1
            $0.settings.baseBranch = "main"
        }]
        state.workspaces = [first, second].map { id in
            .with {
                $0.workspaceID = id
                $0.projectID = project
                $0.name = id == first ? "First" : "Second"
                $0.branch = "work"
                $0.state = .ready
                $0.createdMs = 2
            }
        }
    }
    try await withFixApp(snapshot: snapshot) { app, dock in
        let mac = "rec-box"
        dock.controller.feed.attach(app)
        try await a35Until("the workspace and its live Mac") {
            LiveMachineTarget.resolve(mac, in: app) != nil && app.hosts[mac]?.work.workspaces.count == 2
        }
        app.work.show(workspaceID: first, onHost: mac)
        dock.rootView.layoutSubtreeIfNeeded()
        let reader = AppStatusReader(app: app, dock: dock)
        @MainActor func report(_ count: UInt32 = 0, branch: String = "work", failed: Bool = false, local: Bool = false) {
            let git = BNGitState.with {
                $0.branch = branch
                $0.unpushed = count
                $0.fetchError = failed ? "unavailable" : ""
                $0.noOrigin = local
            }
            app.review.receive(.state(workspaceID: first, git), from: mac)
        }
        let waiting = try #require(AppStatusWords.branch(reader.read(), .none))
        #expect(waiting.tooltip == "On work, push status unavailable")
        report()
        #expect(reader.read().unpushed == 0)
        report(1)
        #expect(reader.read().unpushed == 1)
        report(3, branch: "wrong")
        #expect(reader.read().branch == "work")
        #expect(reader.read().unpushed == nil)
        report(failed: true)
        #expect(reader.read().unpushed == nil)
        report(local: true)
        #expect(reader.read().unpushed == nil)
        report(3)
        #expect(reader.read().unpushed == 3)

        let host = try #require(app.hosts[mac])
        let index = try #require(host.work.workspaces.firstIndex { $0.workspaceID == first })
        app.hosts[mac]?.connectionState = .disconnected
        #expect(reader.read().branch == "work")
        #expect(reader.read().unpushed == nil)
        app.hosts[mac] = host
        app.hosts[mac]?.welcomeHostID = "replacement"
        #expect(reader.read().unpushed == nil)
        app.hosts[mac] = host
        app.hosts[mac]?.work.workspaces[index].createdMs = 3
        #expect(reader.read().unpushed == nil)
        app.hosts[mac] = host
        app.hosts[mac]?.work.workspaces[index].branch = "changed"
        #expect(reader.read().branch == "changed")
        #expect(reader.read().unpushed == nil)
        app.hosts[mac] = host
        report(4)
        #expect(reader.read().unpushed == 4)

        app.review.receive(.ended(workspaceID: first, code: .failedPrecondition, message: "Closed"), from: mac)
        #expect(reader.read().unpushed == nil)
        app.review.reconnected(mac)
        #expect(reader.read().unpushed == nil)
        report(4)
        #expect(reader.read().unpushed == 4)
        app.work.show(workspaceID: second, onHost: mac)
        dock.rootView.layoutSubtreeIfNeeded()
        report(2)
        #expect(reader.read().workspaceID == second)
        #expect(reader.read().unpushed == nil)
    }
}
