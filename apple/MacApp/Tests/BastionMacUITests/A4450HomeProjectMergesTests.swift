import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

// Keep the held A35 transport and give the second Mac a verified pairing and a real project.
private struct A4450Dialer: TransportDialer {
    let peer = A35Host()
    let welcome = BastionID.make()
    let snapshot: BNHostSnapshot

    func dial() async throws -> any Transport {
        Link(base: try await A962bDialer(host: peer).dial(), mac: self)
    }

    struct Link: Transport {
        let base: any Transport
        let mac: A4450Dialer
        func send(_ frame: Data) async throws { try await base.send(frame) }
        func close() async { await base.close() }
        func receive() async throws -> Data? {
            guard let frame = try await base.receive() else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame) else { return frame }
            switch message.body {
            case .welcome:
                message.welcome.protocol = Limits.protocolVersion
                message.welcome.hostID = mac.welcome
                message.welcome.features = ["terminals", "workspaces"]
            case .resumeReset:
                message.resumeReset.epoch = 1
                message.resumeReset.host.snapshot = mac.snapshot
            default: return frame
            }
            return try FrameCodec.encode(message)
        }
    }

    func reads() async -> [BNReadProjectMerges] {
        await peer.commands.compactMap {
            guard case .readProjectMerges(let request) = $0.body else { return nil }
            return request
        }
    }
}

@MainActor private func a4450Node(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [view]
    // Retain AX proxies while walking. SwiftUI can reuse a released proxy's address for a deeper row.
    var seen = [ObjectIdentifier: AnyObject]()
    while let next = pending.popLast() {
        guard seen.updateValue(next, forKey: ObjectIdentifier(next)) == nil else { continue }
        if next.accessibilityIdentifier?() == id { return next }
        if id == "home.projects.create", next.accessibilityLabel?() == "New workspace…" { return next }
        pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4450_selectedProjectChecksOnlyOnPressAndRetiresStaleReadings() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: prior), with: key) }

    let project = BastionID.make(), org = BastionID.make(), login = BastionID.make()
    let mac = A4450Dialer(snapshot: .with {
        $0.projects = [.with {
            $0.projectID = project; $0.organizationID = org; $0.kind = .git; $0.createdMs = 2
            $0.name = "Alpine"; $0.originURL = "https://github.com/studio/alpine.git"
        }]
        $0.organizations = [.with {
            $0.organizationID = org; $0.createdMs = 1; $0.name = "Studio"; $0.gitLoginID = login
        }]
        $0.gitLogins = [makeLogin(BastionID.make(), "Other", account: "other"), makeLogin(login, "Alpine", account: "studio")]
    })
    let tap = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 22)))
    let start = Calendar.current.startOfDay(for: tap)
    let page = Shared<BNProjectMerges?>(BNProjectMerges())
    await mac.peer.set { command in
        guard case .readProjectMerges(let request) = command.body, var reply = page.value else { return nil }
        reply.target = request
        return .projectMerges(reply)
    }

    try await withFixApp { app, dock in
        app.appIsActive = { true }
        app.dialer = { _ in mac }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = "studio"
        record.name = "Studio Mac"
        record.firstHostID = mac.welcome
        try await app.addHost(record)
        try await a35Until("the verified project") { app.hosts["studio"]?.work.projects.first?.projectID == project }
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { .classic }
        model.clock = { tap }
        NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
        dock.controller.window?.setContentSize(NSSize(width: 1100, height: 1300))
        board.open(page: .overview)
        board.view.layoutSubtreeIfNeeded()
        let picked = AgentsProject.ID(hostID: "studio", projectID: project)
        model.titleProject = picked
        model.noteNeedsYouWindow(visible: true)
        model.refresh()
        model.objectWillChange.send()
        #expect(dock.controller.window?.isVisible == false)
        try #require(board.isInFront && !model.isFixture && model.titleProject == picked)
        let work = try #require(NeedsYouWork.of(model))
        let item = try #require(HomeProjectSummary.make(hosts: work.source.hosts(), machines: work.source.machines(),
                                                       rows: []).first { $0.id == picked })
        try #require(item.current(in: work))
        let choice = try #require(app.work.homeProject(item.project, in: model))
        let addition = try #require(choice.addition)
        try #require(addition.machine.welcome == mac.welcome && addition.login?.gitLoginID == login)
        let generation = await addition.machine.connection.chatActionGeneration
        try #require(generation != nil)
        try await a35Until("selected Home project is mounted and uncovered") {
            a4450Node(board.view, "home.projects.create") != nil && !model.needsYou.cover.covered
        }
        let day = HomeProjectDay(item, controller: app.work, model: model, timeZone: .current) {
            model.titleProject == picked && item.current(in: work)
        }
        let context = try #require(day)
        #expect(context.choice.addition?.machine == context.machine)
        #expect(ProjectMergeReport.repository(context.choice.repository.originURL) == "studio/alpine")

        @MainActor func node(_ key: String) -> AnyObject? { a4450Node(board.view, "home.project.merges." + key) }
        @MainActor func detail(_ key: String) -> String {
            guard let element = node(key) else { return "" }
            if let text = element.accessibilityLabel?(), !text.isEmpty { return text }
            let value: (() -> Any?)? = element.accessibilityValue
            return value?() as? String ?? ""
        }
        @MainActor func check(_ expected: String, count: Int) async throws {
            try #require(node("check")?.accessibilityPerformPress?() == true)
            try await a35Until(expected) { detail("result").contains(expected) && node("check") != nil }
            #expect(detail("result").contains("GitHub through"))
            #expect(await mac.reads().count == count)
        }
        try await a35Until("explicit merge control") { node("check") != nil }
        #expect(detail("source").contains("studio/alpine on Studio Mac"))
        #expect(await mac.reads().isEmpty)
        let coveredAction = try #require(node("check"))
        let cover = NSView(frame: dock.controller.root.bounds)
        dock.controller.root.addSubview(cover)
        #expect(PageCover.isCovered(board.view, in: board.view.visibleRect))
        _ = coveredAction.accessibilityPerformPress?()
        cover.removeFromSuperview()
        try await a35Until("the project is uncovered") { node("check") != nil }
        #expect(await mac.reads().isEmpty)
        try await check("0 pull requests", count: 1)
        let reads = await mac.reads()
        let request = try #require(reads.first)
        #expect(request.projectID == project && request.organizationID == org && request.gitLoginID == login)
        #expect(request.repo == "studio/alpine" && request.fromMs == UInt64(start.timeIntervalSince1970 * 1000))
        let merged = BNProjectMerge.with { $0.number = 3; $0.mergedAt = start.ISO8601Format() }
        let later = BNProjectMerge.with { $0.number = 5; $0.mergedAt = tap.ISO8601Format() }
        page.value = .with { $0.merges = [merged, later] }
        try await check("1 pull request", count: 2)
        page.value = .with { $0.cut = true; $0.merges = [merged] }
        try await check("At least 1 pull request", count: 3)
        page.value = .with { $0.cut = true }
        try await check("Incomplete results", count: 4)
        page.value = nil
        try await check("Count unavailable", count: 5)

        let original = try #require(app.hosts["studio"])
        @MainActor func replace(_ change: (inout AppModel.Host) -> Void, eligible: Bool) async throws {
            var host = original
            change(&host)
            app.hosts["studio"] = host
            model.objectWillChange.send()
            try await a35Until("project availability") {
                (node("check") != nil) == eligible && node("pending") == nil && node("result") == nil
            }
        }
        page.value = .with { $0.merges = [merged] }
        await mac.peer.hold { if case .readProjectMerges = $0.body { true } else { false } }
        try #require(node("check")?.accessibilityPerformPress?() == true)
        try await a35Until("held explicit request") {
            let reads = await mac.reads()
            return reads.count == 6 && node("pending") != nil
        }
        try await replace({ $0.work.organizations[0].gitLoginID = "" }, eligible: false)
        await mac.peer.release()
        try await replace({ _ in }, eligible: true)
        try await replace({ $0.work.gitLogins.removeAll { $0.gitLoginID == login } }, eligible: false)
        try await replace({ _ in }, eligible: true)
        try await replace({
            var duplicate = $0.work.projects[0]
            duplicate.projectID = BastionID.make()
            $0.work.projects.append(duplicate)
        }, eligible: false)
        try await replace({ _ in }, eligible: true)
        try await replace({ $0.connectionState = .disconnected }, eligible: false)
        try await replace({ _ in }, eligible: true)
        #expect(await mac.reads().count == 6)
        try await check("1 pull request", count: 7)
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: tap))
        model.clock = { tomorrow }
        model.refresh()
        try await a35Until("rollover clears the report") { node("result") == nil && node("check") != nil }
        model.noteNeedsYouWindow(visible: false)
        try await a35Until("hidden Home retires the action") { node("check") == nil }
        model.noteNeedsYouWindow(visible: true)
        try await a35Until("only a new tap can check again") { node("check") != nil && node("result") == nil }
        #expect(await mac.reads().count == 7)
    }
}
