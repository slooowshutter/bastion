import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3964Host(_ check: @MainActor (A929Host) async throws -> Void) async throws {
    let host = try await A929Host()
    do {
        try await check(host)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

/// Use the actual segmented picker, including its local filter and the page's pinned selection.
@MainActor private func a3964Filter(_ label: String, on dashboard: DashboardController,
                                    afterPress: @MainActor () -> Void = {}) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
    try await a923Until("the requested kind is available") {
        dashboard.view.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [dashboard.view]
        var seen = Set<ObjectIdentifier>()
        while let node = stack.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityLabel?() == label, node.accessibilityPerformPress?() == true {
                afterPress()
                return true
            }
            stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return false
    }
}

@MainActor @Test func a3964_lastTestGoesBackWithinBothFiltersOnlyAfterConfirmation() async throws {
    try await a3964Host { host in
        let box = A959States()
        let bench = try A1712Bench(box, connection: host.connection)
        defer { bench.window.dock.window?.close() }
        let model = bench.model, work = bench.work
        let home = bench.hosts.hosts[0].chip.id
        let project = AgentsProject.ID(hostID: home, projectID: "p-app")
        bench.hosts.hosts[0].work.progress["w-move"] = nil
        work.refresh()
        model.focusNeedsYouProject(project, work: work)
        try await a3964Filter("Test 2", on: bench.dashboard)
        let test = try bench.test(home, "w-beta", "pricing")
        let previous = try bench.test(home, "w-alpha", "signup")
        try await bench.front(test.id, box)
        #expect(model.needsYou.workPosition?.kind == .test)
        #expect(NeedsYouEntry.next(after: test.id, in: bench.entries) != previous.id)
        await host.host.hold { if case .answerTestItem? = $0.body { true } else { false } }
        try #require(work.answer(test, .works))
        #expect(!work.answer(test, .works))
        try await a35Until("the host received this answer") { await a1712Answers(host) == ["w-beta pricing works"] }
        bench.hosts.change("w-beta") { $0.tests[0].answer = .works }
        work.refresh()
        bench.window.root.layoutSubtreeIfNeeded()
        #expect(model.needsYou.picked == test.id && work.done.isEmpty)
        await host.host.release()
        try await a35Until("the host confirmed the test") { work.sending.isEmpty }
        #expect(model.needsYou.picked == previous.id && model.needsYou.projectID == project)
        #expect(model.needsYou.advancedWork == work.done.first?.id)
        #expect(!model.needsYouArmed(previous.id))
        #expect(!work.answer(previous, .works))
        #expect(await host.host.commands.count == 1)
    }
}

@MainActor @Test func a3964_aChiefResultSkipsTheHiddenTestAndChoosesTheVisibleAgent() async throws {
    try await a3964Host { host in
        await a3003Engine(host)
        let box = A959States()
        let bench = try A3003Bench(box, connection: host.connection)
        defer { bench.window.dock.window?.close() }
        let model = bench.model, work = bench.work
        try await a3964Filter("Decide 9", on: bench.dashboard)
        let result = try bench.chief(ChiefSamples.resultItemID)
        let agent = try #require(NeedsYouFilter(bench.entries, kind: .decide).waiting.first)
        try await bench.front(result.item.itemID, box)
        #expect(NeedsYouEntry.next(after: result.id, in: bench.entries) == bench.key(ChiefSamples.testItemID))
        try #require(work.answer(result, choiceID: NeedsYouChiefWords.right))
        try await a35Until("the host confirmed the Chief answer") { work.sending.isEmpty }
        #expect(model.needsYou.picked == agent.id)
        let key = try #require(agent.frontKey)
        #expect(!model.needsYouArmed(key))
        #expect(await a3003Answers(host).count == 1)
        #expect(await host.host.commands.count == 1)
    }
}

@MainActor @Test func a3964_retryUsesTheNextVisibleTaskAndDoesNotTriggerItsButton() async throws {
    try await a3964Host { host in
        let box = A959States()
        let bench = try A1712Bench(box, connection: host.connection)
        defer { bench.window.dock.window?.close() }
        try await a3964Filter("Do 2", on: bench.dashboard)
        let first = try #require(bench.work.todos.first)
        let next = try #require(bench.work.todos.last)
        try await bench.front(first.id, box)
        try #require(bench.work.retry(first))
        try await a35Until("the workspace retry was accepted") { bench.work.sending.isEmpty }
        #expect(bench.model.needsYou.picked == next.id)
        #expect(bench.spy.updates.isEmpty && !bench.model.needsYouArmed(next.id))
        #expect(await host.host.commands.count == 1)
    }
}

@MainActor @Test(arguments: ["replacement", "removal", "selection", "reselection", "filter", "project", "page", "cover", "failure"])
func a3964_anOldReplyCannotTakeOverTheList(_ change: String) async throws {
    try await a3964Host { host in
        let box = A959States()
        let bench = try A1712Bench(box, connection: host.connection)
        defer { bench.window.dock.window?.close() }
        let model = bench.model, work = bench.work
        let home = bench.hosts.hosts[0].chip.id
        let first = try bench.test(home, "w-alpha", "signup")
        let neighbor = try bench.test(home, "w-beta", "pricing")
        let other = try #require(work.tests.last)
        try await bench.front(first.id, box)
        if change == "failure" {
            await host.host.set { _ in a35Error(.failedPrecondition, "Still waiting.") }
        }
        await host.host.hold { if case .answerTestItem? = $0.body { true } else { false } }
        try #require(work.answer(first, .works))
        try await a35Until("the test answer is in flight") { await a1712Answers(host).count == 1 }
        #expect(model.needsYou.pendingWork?.position.next.id == neighbor.id)
        let cover = NSView(frame: bench.window.root.bounds)
        defer { cover.removeFromSuperview() }
        switch change {
        case "replacement": bench.hosts.change("w-beta") { $0.tests[0].title = "A replacement under the same ID" }
        case "removal": bench.hosts.change("w-beta") { $0.tests.removeAll() }
        case "selection": model.pickNeedsYou(other.id)
        case "reselection": model.pickNeedsYou(first.id)
        case "filter":
            try await a3964Filter("Test 4", on: bench.dashboard) {
                // Still in the picker action's turn, before another layout or actor hop.
                #expect(model.needsYou.pendingWork == nil)
            }
            try await a923Until("the same row remains selected in the new filter") {
                bench.window.root.layoutSubtreeIfNeeded()
                return model.needsYou.workPosition?.kind == .test
            }
        case "project": model.focusNeedsYouProject(.init(hostID: home, projectID: "p-app"), work: work)
        case "page":
            model.page = .agents
            model.page = .needsYou
        case "cover": bench.window.root.addSubview(cover)
        default: break
        }
        await host.host.release()
        try await a35Until("the original reply arrived") { work.sending.isEmpty }
        #expect(model.needsYou.advancedWork == nil)
        if change == "selection" { #expect(model.needsYou.picked == other.id) }
        if change == "failure" {
            #expect(work.done.isEmpty && work.failed[first.id] != nil)
            #expect(model.needsYou.picked == first.id && !model.needsYouArmed(first.id))
        } else {
            #expect(work.done.count == 1)
        }
        #expect(await host.host.commands.count == 1)
    }
}
