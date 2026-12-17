import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4470_onlyTheChosenLocalBranchIsReadAndStaleResultsDisappear() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: prior), with: key) }

    let org = BastionID.make(), login = BastionID.make()
    let project = BNProject.with {
        $0.projectID = BastionID.make(); $0.organizationID = org; $0.kind = .git; $0.createdMs = 2
        $0.name = "Alpine"; $0.originURL = "https://github.com/studio/alpine.git"; $0.settings.baseBranch = "main"
    }
    let space = BNWorkspace.with {
        $0.projectID = project.projectID; $0.workspaceID = BastionID.make(); $0.createdMs = 3
        $0.state = .ready; $0.name = "Ski"; $0.branch = "feature/slopes"
    }
    let tap = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 22)))
    let start = Calendar.current.startOfDay(for: tap)
    let head = String(repeating: "a", count: 40)
    let page = Shared(BNBranchCommits.with { $0.head = head; $0.base = String(repeating: "b", count: 40) })
    // Reuse the paired, holdable transport without starting a browser or discovery.
    let mac = A3997Fixture(kind: "string")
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
        host.work.organizations = [.with {
            $0.organizationID = org; $0.createdMs = 1; $0.name = "Studio"; $0.gitLoginID = login
        }]
        host.work.gitLogins = [makeLogin(login, "Alpine", account: "studio")]
        host.work.projects = [project]
        host.work.workspaces = [space]
        app.hosts["studio"] = host

        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { .classic }
        model.clock = { tap }
        NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
        dock.controller.window?.setContentSize(NSSize(width: 1100, height: 1300))
        board.open(page: .overview)
        board.view.layoutSubtreeIfNeeded()
        model.titleProject = AgentsProject.ID(hostID: "studio", projectID: project.projectID)
        model.noteNeedsYouWindow(visible: true)
        model.refresh()
        model.objectWillChange.send()

        @MainActor func node(_ suffix: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var queue: [AnyObject] = [board.view]
            var visited = [ObjectIdentifier: AnyObject]()
            while let element = queue.popLast() {
                guard visited.updateValue(element, forKey: ObjectIdentifier(element)) == nil else { continue }
                if element.accessibilityIdentifier?() == "home.project." + suffix { return element }
                queue += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func detail(_ key: String) -> String {
            guard let element = node("lines." + key) else { return "" }
            if let text = element.accessibilityLabel?(), !text.isEmpty { return text }
            let value: (() -> Any?)? = element.accessibilityValue
            return value?() as? String ?? ""
        }
        @MainActor func check(_ expected: String, count: Int) async throws {
            try #require(node("lines.check")?.accessibilityPerformPress?() == true)
            try await a35Until(expected) { detail("result").contains(expected) && node("lines.check") != nil }
            #expect(await reads().count == count)
        }
        try await a35Until("both Home reports are available") {
            node("merges.check") != nil && node("lines.check") != nil && !model.needsYou.cover.covered
        }
        #expect(detail("source").contains("Studio Mac"))
        #expect(detail("check").contains(space.branch))
        #expect(await reads().isEmpty)
        try await check("0 added · 0 removed", count: 1)
        let target = try #require(await reads().first)
        #expect(target == BranchHistory.Request(workspace: space, project: project)?.target)
        #expect(detail("scope").contains("Local base main · through"))
        #expect(detail("scope").contains(space.branch))

        let midnight = BNBranchCommit.with {
            $0.sha = head; $0.committedMs = UInt64(start.timeIntervalSince1970 * 1000)
            $0.files = 1; $0.linesAdded = 12; $0.linesRemoved = 4
        }
        var atTap = midnight
        atTap.sha = String(repeating: "c", count: 40)
        atTap.committedMs = UInt64(tap.timeIntervalSince1970 * 1000)
        page.change { $0.commits = [midnight, atTap]; $0.remoteBase = true }
        try await check("12 added · 4 removed", count: 2)
        #expect(detail("scope").contains("Origin tracking base main"))
        page.change { $0.cut = true }
        try await check("Incomplete history", count: 3)
        #expect(!detail("result").contains("added"))
        #expect(node("merges.check") != nil)

        let original = try #require(app.hosts["studio"])
        @MainActor func replace(_ change: (inout AppModel.Host) -> Void, action: String?) async throws {
            var next = original
            change(&next)
            app.hosts["studio"] = next
            model.objectWillChange.send()
            try await a35Until("discard old results and verify branch choices") {
                node("lines.result") == nil && node("lines.pending") == nil
                    && (node("lines.check") != nil) == (action == "check")
                    && (node("lines.menu") != nil) == (action == "menu")
            }
        }
        page.change { $0.cut = false }
        await mac.wire.hold { if case .readBranchCommits = $0.body { true } else { false } }
        try #require(node("lines.check")?.accessibilityPerformPress?() == true)
        try await a35Until("hold the explicit read") {
            let requests = await reads()
            return requests.count == 4 && node("lines.pending") != nil
        }
        try await replace({ $0.work.workspaces[0].createdMs += 1 }, action: "check")
        await mac.wire.release()
        try await replace({ $0.work.workspaces[0].movedMs = 4 }, action: nil)
        try await replace({ _ in }, action: "check")
        try await replace({ $0.connectionState = .disconnected }, action: nil)
        try await replace({ _ in }, action: "check")
        var another = space
        another.workspaceID = BastionID.make()
        try await replace({ $0.work.workspaces.append(another) }, action: nil)
        another.branch = "feature/snow"
        try await replace({ $0.work.workspaces.append(another) }, action: "menu")
        try await replace({
            $0.work.projects[0].originURL = ""
            $0.work.gitLogins.removeAll()
        }, action: "check")
        #expect(node("merges.check") == nil)
        #expect(await reads().count == 4)
        try await check("12 added · 4 removed", count: 5)
        model.noteNeedsYouWindow(visible: false)
        try await a35Until("hidden Home retires the reading") { node("lines.result") == nil && node("lines.check") == nil }
        #expect(await reads().count == 5)
    }
}
