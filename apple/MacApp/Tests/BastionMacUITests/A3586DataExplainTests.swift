import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3586Plan() -> BNDataResult {
    let lines = [
        "Nested Loop  (cost=0.15..2.39 rows=8 width=32) (actual time=0.014..0.107 rows=5 loops=1)",
        "  ->  Seq Scan on teams  (cost=0.00..1.55 rows=4 width=16) (actual time=0.005..0.009 rows=3 loops=1)",
        "        Filter: active",
        "  ->  Index Scan using player_team on players  (cost=0.05..0.33 rows=2 width=16) (actual time=0.003..0.020 rows=2 loops=3)",
        "        Index Cond: (team_id = teams.id)",
        "Planning Time: 0.091 ms",
        "Execution Time: 0.116 ms"
    ]
    return BNDataResult.with {
        $0.tag = "EXPLAIN"
        $0.columns = [.with { $0.name = "QUERY PLAN" }]
        $0.rows = lines.map { line in .with { $0.cells = [.with { $0.text = line }] } }
    }
}

@Test func a3586_oneReadOnlySelectionKeepsOriginalLiteralsAndComments() throws {
    func statement(_ sql: String) throws -> String {
        try DataSQLFormatter.explain(sql, selection: NSRange(location: 0, length: sql.utf16.count)).sql
    }
    for sql in [
        "WITH t AS (SELECT ';' AS s) SELECT s FROM t; -- ;",
        "/* outer /* nested ; */ */ SELECT \"delete\", $tag$; DELETE$tag$, E'\\'';",
        "VALUES (1), (2);", "TABLE teams;", "select '🗂️'", "SELECT 1 UNION ALL SELECT 2"
    ] {
        #expect(try statement(sql) == sql)
    }
    for sql in [
        "select 1; select 2", "select 1;;", "select 1; .drop", "select 'open", "select /* unclosed",
        "select 'ambiguous\\'", "WITH t AS (DELETE FROM teams RETURNING *) SELECT * FROM t",
        "SELECT * INTO teams FROM players", "SELECT 1 FOR UPDATE", "EXPLAIN ANALYZE SELECT 1",
        "SELECT (1", "SELECT", "SELECT '\u{202e}'", "SELECT '\u{0}'", "DELETE FROM teams",
        "SELECT " + String(repeating: "1", count: Limits.dataSqlMaxBytes),
        "SELECT 1 SELECT 2", "SELECT @$$'$$; SELECT 1; --'"
    ] {
        #expect(throws: DataSQLFormatter.Failure.self) { try statement(sql) }
    }
    for sql in ["/* SELECT 1 */", "SELECT $sql$SELECT 1$sql$", "SELECT 'SELECT 1'"] {
        #expect(throws: DataSQLFormatter.Failure.self) {
            try DataSQLFormatter.explain(sql, selection: (sql as NSString).range(of: "SELECT 1"))
        }
    }
}

@MainActor @Test func a3586_planUsesOnlyReportedStepsAndTiming() throws {
    var raw = a3586Plan()
    let plan = DataExplainPlan(raw)
    try #require(plan.steps.count == 3)
    #expect(plan.fallback == nil && plan.slowest == 0)
    #expect(plan.planning == "0.091" && plan.execution == "0.116")
    #expect(plan.steps.map(\.level) == [0, 1, 1])
    #expect(plan.steps[1].scan?.contains("sequentially") == true)
    #expect(plan.steps[1].details == ["Filter: active"])
    #expect(plan.steps[2].scan?.contains("index scan") == true)
    #expect(plan.steps[2].estimate == 2 && plan.steps[2].actual == "2")
    #expect(plan.steps[2].loops == 3 && plan.steps[2].inclusive == 0.06)
    #expect(DataExplainView.destination(for: .downArrow, from: 0, in: plan) == 1)
    #expect(DataExplainView.destination(for: .end, from: 0, in: plan) == 2)
    #expect(DataExplainView.destination(for: .upArrow, from: 0, in: plan) == 0)
    #expect(DataExplainView.destination(for: .home, from: 2, in: plan) == 0)
    raw.rows[3].cells[0].text = "  ->  Result  (cost=0.01..0.02 rows=1 width=1) (never executed)"
    let absent = try #require(DataExplainPlan(raw).steps.last)
    #expect(absent.inclusive == nil && absent.actual == nil && absent.facts.contains("Never executed"))
}

@Test func a3586_incompleteAndMalformedPlansKeepRawFallback() {
    func check(_ edit: (inout BNDataResult) -> Void) {
        var raw = a3586Plan()
        edit(&raw)
        let plan = DataExplainPlan(raw)
        #expect(plan.fallback != nil && plan.steps.isEmpty && plan.slowest == nil)
        #expect(plan.planning == nil && plan.execution == nil)
    }
    check { $0.more = true }
    check { $0.rows[1].cells[0].cut = true }
    check { $0.rows[0].cells[0].text = "unavailable" }
    check { $0.rows[0].cells = [] }
    check { $0.rows[1].cells[0].text = "  ->  Seq Scan (cost=unknown)" }
    check { $0.rows.removeLast() }
    check { $0.columns[0].name = "other" }
    check { $0.rows = [] }
}

@MainActor
private struct A3586Scene {
    let spy = DataRequests()
    let wire = A923Host()

    func use(_ action: @MainActor (DataSQLEditor, NSTextView, NSWindow, NSView) async throws -> Void) async throws {
        var database = DataSample.local
        database.tag = .production
        spy.model.connections = [database]
        try await spy.openBrowser()
        spy.model.show(.console)
        let root = NSHostingView(rootView: DataConsoleView(model: spy.model).background(DataLook.work))
        let window = host(root, size: NSSize(width: 580, height: 660))
        defer { window.close() }
        let text = try #require(find(root, CodeViewID.text) as? NSTextView)
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        var parent = text.superview
        while let view = parent, !(view is DataSQLEditor) { parent = view.superview }
        let editor = try #require(parent as? DataSQLEditor)
        try #require(window.makeFirstResponder(text))
        await wire.set { _ in .dataResult(a3586Plan()) }
        let link = try await a923Connect(wire)
        spy.model.explainConnection = { link }
        do {
            try await action(editor, text, window, root)
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }

    var queries: [BNRunDataQuery] {
        get async {
            await wire.commands.compactMap {
                if case .runDataQuery(let sent)? = $0.command.body { sent } else { nil }
            }
        }
    }

    func review(_ editor: DataSQLEditor) async throws -> DataExplainRequest {
        editor.explain()
        try await spy.wait { editor.explanation != nil }
        return try #require(editor.explanation)
    }

    func snapshot(_ root: NSView, _ name: String) throws {
        root.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3586-\(name).png")
    }
}

@MainActor @Test func a3586_commandEReviewsTheExactProductionReadAndConfirmationOnlyRunsOnce() async throws {
    let scene = A3586Scene()
    let spy = scene.spy
    try await scene.use { editor, text, window, root in
        let query = "SELECT * FROM teams WHERE active;"
        let document = "SELECT '🌏';\n\n" + query + "\n\nSELECT 3"
        text.insertText(document, replacementRange: text.selectedRange())
        let range = (document as NSString).range(of: query)
        text.setSelectedRange(range)
        let shortcut = try #require(keyEvent("e", .command))
        try #require(window.makeFirstResponder(nil))
        _ = editor.performKeyEquivalent(with: shortcut)
        #expect(editor.checking == nil && editor.explanation == nil)
        try #require(window.makeFirstResponder(text))
        try #require(window.performKeyEquivalent(with: shortcut))
        try await spy.wait { editor.explanation != nil }
        let review = try #require(editor.explanation)
        #expect(review.database.tag == .production)
        #expect(review.sql == "EXPLAIN (ANALYZE) " + query)
        #expect(await scene.queries.isEmpty)
        let app: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
        defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
        @MainActor func nodes() -> [String: AnyObject] {
            root.layoutSubtreeIfNeeded()
            var index: [String: AnyObject] = [:]
            var seen = Set<ObjectIdentifier>()
            var stack: [AnyObject] = [root]
            while let item = stack.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if let id = item.accessibilityIdentifier?() { index[id] = item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return index
        }
        try await spy.wait { nodes()["data.explain.confirm"] != nil }
        try scene.snapshot(root, "preview")
        let controls = nodes()
        try #require(controls["data.explain.confirm"]?.accessibilityPerformPress?() == true)
        editor.confirm(review)
        try await spy.wait { spy.model.consolePlan != nil }
        let sent = await scene.queries
        try #require(sent.count == 1)
        #expect(sent[0].sql == review.sql && !sent[0].runID.isEmpty)
        #expect(sent[0].workspaceID == review.workspace && sent[0].connectionID == review.database.connectionID)
        #expect(text.string == document && text.selectedRange() == range)
        #expect(spy.model.statements == [query])
        #expect(spy.model.consoleStatement == nil && spy.model.console == a3586Plan())
        try await spy.wait { nodes()["data.explain.step.0"] != nil }
        let label = nodes()["data.explain.step.0"]?.accessibilityLabel?() ?? ""
        #expect(label.contains("Slowest"))
        #expect(nodes()["data.agent.preview"] == nil)
        try scene.snapshot(root, "plan")
    }
}

@MainActor @Test func a3586_rejectsStalePreviewSelectionAndWorkspaceAndHiddenDialect() async throws {
    let scene = A3586Scene()
    let spy = scene.spy
    try await scene.use { editor, text, _, _ in
        text.insertText("SELECT 1;\n\nSELECT 2", replacementRange: text.selectedRange())
        let first = try await scene.review(editor)
        editor.submit()
        #expect(spy.bodies.isEmpty && spy.model.statements.isEmpty)
        let escape = try #require(keyEvent("\u{1b}", code: escapeKey))
        try #require(editor.performKeyEquivalent(with: escape))
        try #require(editor.explanation == nil)
        editor.confirm(first)
        let next = try await scene.review(editor)
        text.setSelectedRange(.init(location: 0, length: 0))
        editor.confirm(next)
        try await spy.wait { editor.checking == nil }
        let replacement = try await scene.review(editor)
        let current = spy.model.explainConnection
        let another = try await a923Connect(A923Host())
        spy.model.explainConnection = { another }
        editor.confirm(replacement)
        try await spy.wait { editor.checking == nil }
        await another.stop()
        spy.model.explainConnection = current
        let stale = try await scene.review(editor)
        spy.model.workspaceID = "another"
        editor.confirm(stale)
        try await spy.wait { editor.checking == nil }
        #expect(await scene.queries.isEmpty)
        #expect(spy.model.consolePlan == nil && spy.model.statements.isEmpty)
        spy.model.connections = DataSample.connections
        spy.model.open(DataSample.sqlite.connectionID)
        try await spy.settled()
        spy.model.show(.console)
        try #require(spy.model.selected?.kind == .sqlite)
        #expect(DataExplainRequest.target(spy.model) == nil)
    }
}

@MainActor @Test func a3586_stopsTheConfirmedRunWithoutOfferingUnconfirmedReplay() async throws {
    let scene = A3586Scene()
    let spy = scene.spy
    try await scene.use { editor, text, _, _ in
        await scene.wire.hold { _ in true }
        text.insertText("SELECT 1", replacementRange: text.selectedRange())
        let review = try await scene.review(editor)
        editor.confirm(review)
        try await a923Until("plan query") { await !scene.queries.isEmpty }
        let sent = try #require(await scene.queries.first)
        #expect(spy.model.consoleRun?.id == sent.runID)
        spy.model.stopConsole(sent.runID)
        try await spy.wait { spy.model.stoppedQuery?.status == .requested }
        await scene.wire.release()
        let stopped = try #require(spy.model.stoppedQuery)
        #expect(stopped.run.statement == nil)
        editor.repeatQuery(stopped)
        #expect(spy.bodies == [.stopDataRun(.with { $0.runID = sent.runID })])
        #expect(await scene.queries.count == 1)
        #expect(spy.model.console == nil && !spy.model.isRunning)
    }
}

@MainActor @Test func a3586_errorsPointAtTheOriginalSelectionAndCutResultsStayRaw() async throws {
    let scene = A3586Scene()
    let spy = scene.spy
    try await scene.use { editor, text, _, root in
        let sql = "SELECT 1;\n\nSELECT missing"
        text.insertText(sql, replacementRange: text.selectedRange())
        let query = try await scene.review(editor)
        let failure = BNDataResult.with {
            $0.error.message = "Missing column"
            $0.error.position = UInt32("EXPLAIN (ANALYZE) SELECT ".unicodeScalars.count + 1)
        }
        await scene.wire.set { _ in .dataResult(failure) }
        editor.confirm(query)
        try await spy.wait { spy.model.console?.hasError == true }
        let error = try #require(spy.model.console?.error)
        #expect(error.position == 8)
        editor.showError(error)
        #expect(text.selectedRange().location == (sql as NSString).range(of: "missing").location)
        #expect(spy.model.consolePlan == nil)
        let next = try await scene.review(editor)
        await scene.wire.set { _ in
            var raw = a3586Plan()
            raw.more = true
            return .dataResult(raw)
        }
        editor.confirm(next)
        try await spy.wait { spy.model.consolePlan?.fallback != nil }
        #expect(spy.model.console?.rows == a3586Plan().rows)
        #expect(spy.model.consoleStatement == nil)
        try scene.snapshot(root, "raw")
    }
}
