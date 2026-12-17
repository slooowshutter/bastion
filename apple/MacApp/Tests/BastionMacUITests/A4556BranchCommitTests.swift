import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4556_onlyAnExplicitVisibleCheckShowsTheVerifiedHeadTime() async throws {
    let mac = A3997Fixture(kind: "string")
    let organization = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio"; $0.createdMs = 1 }
    let project = BNProject.with {
        $0.projectID = BastionID.make(); $0.organizationID = organization.organizationID; $0.kind = .git; $0.createdMs = 2
        $0.name = "Alpine"; $0.originURL = "https://github.com/studio/alpine.git"; $0.settings.baseBranch = "main"
    }
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make(); $0.projectID = project.projectID; $0.state = .ready
        $0.createdMs = 3; $0.name = "Snow"; $0.branch = "feature/snow"
    }
    let head = BNBranchCommit.with {
        $0.sha = String(repeating: "a", count: 40); $0.committedMs = 1_704_110_400_000; $0.subject = "Private draft"
    }
    let page = Shared(BNBranchCommits.with {
        $0.head = head.sha; $0.base = String(repeating: "b", count: 40); $0.remoteBase = true
        $0.commits = [head, .with { $0.sha = String(repeating: "c", count: 40); $0.committedMs = head.committedMs + 86_400_000 }]
        $0.cut = true
    })
    await mac.wire.set { command in
        guard case .readBranchCommits(let request) = command.body else { return nil }
        var reply = page.value
        reply.target = request
        return .branchCommits(reply)
    }
    func reads() async -> [BNReadBranchCommits] {
        await mac.wire.commands.compactMap {
            guard case .readBranchCommits(let request) = $0.command.body else { return nil }
            return request
        }
    }

    try await withFixApp { app, dock in
        app.appIsActive = { true }
        app.dialer = { _ in mac }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = "studio"
        record.name = "Studio Mac"
        record.firstHostID = mac.hostID
        try await app.addHost(record)
        try await a35Until("verified Mac snapshot") {
            app.hosts["studio"]?.state.epoch != nil && LiveMachineTarget.resolve("studio", in: app)?.welcome == mac.hostID
        }
        var host = try #require(app.hosts["studio"])
        host.clockOffset = 0
        host.work.organizations = [organization]
        host.work.projects = [project]
        host.work.workspaces = [space]
        app.hosts["studio"] = host
        let setup = app.getStarted
        setup.refresh()
        setup.send(.choose(machineID: "studio"))
        setup.send(.open(.project))
        dock.openGetStarted(setup.panel, alone: true)
        dock.window?.setContentSize(NSSize(width: 1060, height: 760))
        setup.send(.next)
        @MainActor func button() -> GSButton? {
            dock.rootView.layoutSubtreeIfNeeded()
            return find(setup.view, GetStartedID.branchCommit) as? GSButton
        }
        @MainActor func available() async throws -> GSButton {
            try await a35Until("visible branch commit check") { button()?.isOff == false }
            return try #require(button())
        }
        let first = try await available()
        #expect(await reads().isEmpty)
        first.press()
        first.press()
        let date = Date(timeIntervalSince1970: Double(head.committedMs) / 1_000).formatted(date: .abbreviated, time: .shortened)
        try await a35Until("cut history retains the head, regardless of timestamp order") {
            shownText(setup.view).contains(date)
        }
        #expect(!shownText(setup.view).contains(head.subject))
        let request = try #require(BranchHistory.Request(workspace: space, project: project))
        #expect(await reads() == [request.target])
        page.change { $0.cut = false; $0.commits = [] }
        try await available().press()
        try await a35Until("no commit beyond the base") { shownText(setup.view).contains("No commit beyond the base") }
        #expect(!shownText(setup.view).contains(date))
        page.change { $0.commits = [head]; $0.commits[0].committedMs = 4_102_444_800_000 }
        try await available().press()
        try await a35Until("future dates are not trusted") { shownText(setup.view).contains("time could not be verified") }

        page.change { $0.commits = [head] }
        await mac.wire.hold { if case .readBranchCommits = $0.body { true } else { false } }
        let held = try await available()
        held.press()
        try await a35Until("hold the read") { await reads().count == 4 }
        setup.send(.back)
        #expect(button() == nil)
        setup.send(.next)
        let returned = try await available()
        await mac.wire.release()
        held.press()
        app.hosts["studio"]?.work.projects[0].originURL += ".changed"
        returned.press()
        setup.refresh()
        #expect(!shownText(setup.view).contains(date))
        @MainActor func unavailable(_ edit: (inout AppModel.Host) -> Void) {
            var changed = host
            edit(&changed)
            app.hosts["studio"] = changed
            setup.refresh()
            #expect(button() == nil)
        }
        unavailable { $0.work.projects.removeAll() }
        unavailable { $0.work.projects.append(project) }
        unavailable { $0.work.workspaces.append(space) }
        unavailable { $0.work.workspaces[0].movedMs = 4 }
        unavailable { $0.verifiedClockOffset = nil }
        unavailable { $0.connectionState = .disconnected }
        app.hosts["studio"] = host
        setup.refresh()
        let last = try await available()
        #expect(!shownText(setup.view).contains(date))
        dock.closeGetStarted()
        last.press()
        #expect(await reads() == Array(repeating: request.target, count: 4))
    }
}
