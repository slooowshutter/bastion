import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3587Nodes(_ bench: A1712Bench) -> [AnyObject] {
    bench.window.root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [bench.dashboard.view]
    var visited = Set<ObjectIdentifier>()
    var result: [AnyObject] = []
    while let node = pending.popLast() {
        guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
        result.append(node)
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return result
}

@MainActor private func a3587Shot(_ bench: A1712Bench, _ name: String) throws {
    let view = bench.dashboard.view
    // Snapshotter positions its root at zero. Restore the actual pane
    // before waiting for a motionless request and its full delay.
    let frame = view.frame
    defer { view.frame = frame }
    let png = try Snapshotter.png(of: view, size: view.bounds.size)
    Attachment.record(png, named: "a3587-\(name).png")
    #expect(inkShare(of: png, background: bench.model.look.tokens.work.color()) > 0.02)
}

@MainActor @Test func a3587_kindsAndMachineFactFollowTheLayoutAndTestButtonRejectsAChangedCard() async throws {
    try await a2206Layout(.classic) {
        let box = A959States()
        let bench = try A1712Bench(box)
        let model = bench.model
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let app: NSObject = NSApplication.shared
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
        defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
        let group = try #require(bench.window.view.model.group(holding: DashboardController.panelID)).id
        bench.window.view.change { $0.maximize(group) }
        try await bench.until("the Dashboard is wide") { bench.dashboard.view.bounds.width >= NeedsYouMetrics.splitFrom }
        let test = try #require(bench.work.tests.first { $0.item.id == "signup" })
        let todo = try #require(bench.work.todos.first)
        let approval = try a959Item(bench.dashboard, "c-ask")
        let failed = try a959Item(bench.dashboard, "c-fail")
        let entries = [NeedsYouEntry.agent(approval), .agent(failed), .test(test), .todo(todo)]
        #expect(entries.map(\.notionTone) == [.orange, .red, .blue, .purple])
        try await bench.front(test.id, box)
        #expect(!a3587Nodes(bench).contains { ($0.accessibilityLabel?() ?? "").contains("Runs on") })
        try a3587Shot(bench, "classic")
        AppearanceSettings.current.layout = .notion
        await Task.yield()
        bench.window.root.layoutSubtreeIfNeeded()
        try a3587Shot(bench, "notion-test")
        try await a923Until("the test shows the real machine") {
            a3587Nodes(bench).contains {
                let label = $0.accessibilityLabel?() ?? ""
                return label.contains("Runs on") && label.contains(test.hostName)
            }
        }
        #expect(model.needsYou.picked == test.id)
        let segment = try #require(a3587Nodes(bench).first { $0.accessibilityLabel?() == "Test 4" })
        try #require(segment.accessibilityPerformPress?() == true)
        try await bench.front(test.id, box)
        #expect(model.needsYouArmed(test.id))
        bench.hosts.change("w-alpha") { $0.tests[0].steps = ["Try the updated screen."] }
        #expect(!bench.work.answer(test, .works))
        #expect(model.needsYou.refusal?.text == NeedsYouWork.changed)
        #expect(bench.work.doneToday.isEmpty)
    }
}

@MainActor @Test func a3587_narrowWaitingFailedAndDoneKeepTheFullApprovalDelay() async throws {
    try await a2206Layout(.notion) {
        let box = A959States()
        let bench = try A1712Bench(box)
        let model = bench.model
        let ask = try a959Item(bench.dashboard, "c-ask")
        let key = try #require(ask.frontKey)
        model.pickNeedsYou(ask.id)
        try await bench.until("the stacked request appears") {
            bench.dashboard.view.bounds.width < NeedsYouMetrics.splitFrom && model.needsYou.shownSince[key] != nil
                && model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
        }
        #expect(!model.needsYouArmed(key))
        try await a959ScrollIntoView(bench.window, bench.dashboard, key)
        try a3587Shot(bench, "notion-ask")
        let ready = try await a959Front(bench.window, bench.dashboard, box, "c-ask")
        #expect(model.needsYouArmed(key))
        var sends = 0
        model.needsYou.send = { _, _, done in sends += 1; done(nil) }
        let deny = try a959Button(ready, "Deny")
        try #require(model.perform(deny.action, for: ready), "\(model.needsYou.refusal?.text ?? "No refusal")")
        #expect(!model.perform(deny.action, for: ready))
        #expect(sends == 1)
        a959Resolve(box, "c-ask")
        model.refresh()
        try await bench.until("the answered item is done") { !model.needsYouDone.isEmpty }
        #expect(model.needsYouDone.first?.id == key)
        let failed = try await a959Front(bench.window, bench.dashboard, box, "c-fail")
        #expect(model.needsYou.picked == failed.id)
        try a3587Shot(bench, "notion-failed-done")
    }
}
