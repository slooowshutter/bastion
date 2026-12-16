import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4490_expandingAndClosingMergesIsLocalAndRecheckReplacesThem() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: prior), with: key) }

    let org = BastionID.make(), login = BastionID.make()
    let project = BNProject.with {
        $0.projectID = BastionID.make(); $0.organizationID = org; $0.kind = .git; $0.createdMs = 2
        $0.name = "Alpine"; $0.originURL = "https://github.com/studio/alpine.git"
    }
    let mac = A3997Fixture(kind: "string")
    let tap = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 22)))
    let row = BNProjectMerge.with {
        $0.number = 9; $0.mergedAt = Calendar.current.startOfDay(for: tap).ISO8601Format()
    }
    let page = Shared(BNProjectMerges.with { $0.merges = [row]; $0.cut = true })
    await mac.wire.set { command in
        guard case .readProjectMerges(let target) = command.body else { return nil }
        var response = page.value
        response.target = target
        return .projectMerges(response)
    }
    func reads() async -> Int {
        await mac.wire.commands.count { if case .readProjectMerges = $0.command.body { true } else { false } }
    }

    try await withFixApp { app, dock in
        app.appIsActive = { true }
        app.dialer = { _ in mac }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = "studio"
        record.name = "Studio Mac"
        record.firstHostID = mac.hostID
        try await app.addHost(record)
        try await a35Until("current Mac") {
            app.hosts["studio"]?.state.epoch != nil && LiveMachineTarget.resolve("studio", in: app)?.welcome == mac.hostID
        }
        var host = try #require(app.hosts["studio"])
        host.work.organizations = [.with {
            $0.organizationID = org; $0.createdMs = 1; $0.name = "Studio"; $0.gitLoginID = login
        }]
        host.work.gitLogins = [makeLogin(login, "Alpine", account: "studio")]
        host.work.projects = [project]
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
                if element.accessibilityIdentifier?() == "home.project.merges." + suffix { return element }
                queue += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ suffix: String) async throws {
            try await a35Until("available \(suffix)") { node(suffix) != nil && !model.needsYou.cover.covered }
            try #require(node(suffix)?.accessibilityPerformPress?() == true)
        }
        #expect(node("recent") == nil)
        try await press("check")
        try await a35Until("a scoped disclosure") { node("recent") != nil }
        #expect(node("recent")?.accessibilityLabel?() == "Recent merges for studio/alpine on Studio Mac")
        #expect(node("row.9") == nil)
        try await press("recent")
        try await a35Until("verified row") { node("row.9") != nil }
        try await press("recent")
        try await a35Until("collapsed report") { node("row.9") == nil }
        try await press("recent")
        try await a35Until("reopened report") { node("row.9") != nil }
        #expect(await reads() == 1)

        page.change { $0.merges[0].number = 12 }
        try await press("check")
        try await a35Until("fresh collapsed report") {
            let count = await reads()
            return count == 2 && node("recent") != nil && node("row.9") == nil && node("row.12") == nil
        }
        try await press("recent")
        try await a35Until("new row") { node("row.12") != nil && node("row.9") == nil }
        model.noteNeedsYouWindow(visible: false)
        try await a35Until("hidden Home") { node("row.12") == nil && node("recent") == nil }
        #expect(await reads() == 2)
    }
}
