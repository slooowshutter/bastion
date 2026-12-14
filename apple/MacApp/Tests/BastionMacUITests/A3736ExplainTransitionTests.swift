import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private final class A3736Scene {
    let requests = DataRequests()
    let wire = A923Host()
    var renderedBusy = false
    var startedReview = false
    var beforeIdleDelivery = false
    var reviewOnIdle: (() -> Void)?

    func use(_ check: @MainActor (DataSQLEditor, NSView) async throws -> Void) async throws {
        let model = requests.model
        // Installing the in-memory request transport invalidates the cached discovery.
        model.connections = [DataSample.local]
        try await requests.openBrowser()
        model.show(.console)
        model.sql = "SELECT missing"
        let root = NSHostingView(rootView: A3736Console(model: model, scene: self))
        let window = host(root, size: NSSize(width: 720, height: 640))
        defer { window.close() }
        let text = try #require(find(root, CodeViewID.text) as? NSTextView)
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        var parent = text.superview
        while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
        let editor = try #require(parent as? DataSQLEditor)
        try #require(window.makeFirstResponder(text))
        let link = try await a923Connect(wire)
        model.explainConnection = { link }
        do {
            try #require(DataExplainRequest.target(model) != nil)
            editor.explain()
            try #require(editor.checking != nil)
            try await a923Until("initial Explain preview") { editor.explanation != nil }
            try await check(editor, root)
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }
}

private struct A3736Console: View {
    @ObservedObject var model: DataModel
    let scene: A3736Scene

    var body: some View {
        VStack(spacing: 0) {
            DataConsoleView(model: model)
                .onChange(of: model.busy) { _, busy in scene.renderedBusy = busy }
            // This sibling receives the transition during the same update, before the console
            // handles it. Verify this order explicitly instead of assuming a run-loop delay.
            Color.clear.frame(height: 0)
                .onChange(of: model.busy) { _, busy in
                    if !busy { scene.reviewOnIdle?() }
                }
        }
    }
}

@MainActor @Test func a3736_newReviewSurvivesThePriorQueryGoingIdle() async throws {
    let scene = A3736Scene()
    let model = scene.requests.model
    try await scene.use { editor, root in
        let first = try #require(editor.explanation)
        await scene.wire.hold { _ in true }
        await scene.wire.set { _ in
            .dataResult(.with {
                $0.error.message = "Missing column"
                $0.error.position = UInt32("EXPLAIN (ANALYZE) SELECT ".unicodeScalars.count + 1)
            })
        }
        editor.confirm(first)
        try await a923Until("first query rendered while awaiting the reply") {
            root.layoutSubtreeIfNeeded()
            return scene.renderedBusy && model.consoleRun != nil
        }
        try await a923Until("first confirmed query reached the host") { await scene.wire.commands.count == 1 }

        scene.reviewOnIdle = {
            scene.beforeIdleDelivery = scene.renderedBusy && !model.busy
            guard let result = model.console, result.hasError else { return }
            editor.showError(result.error)
            editor.explain()
            scene.startedReview = editor.checking != nil
        }
        defer { scene.reviewOnIdle = nil }
        await scene.wire.release()
        try await a923Until("the new review finished and the console rendered idle") {
            root.layoutSubtreeIfNeeded()
            return scene.startedReview && !scene.renderedBusy && editor.checking == nil
        }
        scene.reviewOnIdle = nil
        try #require(scene.beforeIdleDelivery)
        let second = try #require(editor.explanation, "The late idle notification cancelled the new review")
        #expect(first.id != second.id && first.sql == second.sql)
        #expect(model.console?.error.position == 8)
        #expect(await scene.wire.commands.count == 1)
        editor.confirm(first)
        #expect(editor.checking == nil && editor.explanation?.id == second.id)
        await scene.wire.set { _ in .dataResult(.with { $0.more = true }) }
        editor.confirm(second)
        editor.confirm(second)
        try await a923Until("second confirmed result") { model.consolePlan?.fallback != nil }
        #expect(await scene.wire.commands.count == 2)
        #expect(scene.requests.bodies.isEmpty)
    }
}

@MainActor @Test func a3736_enteringBusyStillCancelsAnOldReview() async throws {
    let scene = A3736Scene()
    try await scene.use { editor, root in
        let stale = try #require(editor.explanation)
        let model = scene.requests.model
        model.run("SELECT 1")
        root.layoutSubtreeIfNeeded()
        try #require(scene.renderedBusy && model.busy)
        #expect(editor.explanation == nil && editor.checking == nil)
        try await scene.requests.settled()
        editor.confirm(stale)
        #expect(editor.checking == nil)
        #expect(await scene.wire.commands.isEmpty)
        #expect(scene.requests.bodies.count == 1)
    }
}
