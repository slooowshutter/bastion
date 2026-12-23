import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4642Result(_ values: [String]) -> BNDataResult {
    func cell(_ text: String) -> BNDataCell {
        .with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
    }
    var result = BNDataResult()
    result.tag = "SELECT"
    result.columns = ["", "real", "integer", "text"].map { type in
        .with { $0.name = "scores_label"; $0.type = type }
    }
    result.columns[2].name = "authorization"
    result.rows = values.enumerated().map { index, value in
        .with { $0.cells = [cell(value), cell(String(-index)), cell("885411"), cell("538101")] }
    }
    return result
}

@Test func a4642_lineKeepsActualPositionsAndBreaksAtEveryOmission() throws {
    var result = a4642Result(["-19", "2", "3", "7", "8", "9", "bad", "[masked]", "1e8888", "1e-999", "0x1", "4", "7"])
    result.more = true
    result.rows[1].cells[0] = .with { $0.isNull = true }
    result.rows[2].cells[0].cut = true
    result.rows[3].cells[0].bytes = 0
    result.rows[4].cells = []
    result.rows[5].cells.append(BNDataCell())
    let line = try DataResultChart(result, column: 0, mode: .line)
    try #require(line.points.map(\.row) == [0, 11, 12])
    #expect(!line.points[1].follows(line.points[0]) && line.points[2].follows(line.points[1]))
    #expect(line.points[1].x == 11.5 / 13)
    #expect(line.across.isEmpty && line.summary.contains("10 omitted") && line.summary.contains("total unknown"))
    #expect(line.detail(1).contains("Row 12") && line.detail(3).isEmpty)
    #expect(throws: DataResultProfile.Failure.invalid) { try DataResultChart(result, column: 0, mode: .scatter(1)) }
}

@Test func a4642_scatterRequiresCompleteVisibleColumnsAndRetainsOnlyCoordinates() throws {
    var result = a4642Result(["-372849", "2.5e-3", "+884521", ".5"])
    let scatter = try DataResultChart(result, column: 0, mode: .scatter(1))
    #expect(scatter.across == [1] && scatter.points.first?.x == 1 && scatter.points.last?.x == 0)
    #expect(scatter.summary.contains("X column 2") && scatter.summary.contains("Y column 1"))
    let display = String(reflecting: scatter) + scatter.summary + scatter.detail(0)
    for text in ["scores_label", "authorization", "-372849", "884521", "885411", "538101"] {
        #expect(!display.contains(text))
    }
    for index in [2, 3] {
        let profile = try DataResultProfile(result, column: index)
        #expect(!profile.canChart)
        #expect(throws: DataResultProfile.Failure.invalid) { try DataResultChart(result, column: index, mode: .line) }
        #expect(throws: DataResultProfile.Failure.invalid) { try DataResultChart(result, column: 0, mode: .scatter(index)) }
    }
    result.rows[0].cells[1].cut = true
    let chart = try DataResultChart(result, column: 0, mode: .bars)
    #expect(chart.across.isEmpty)
    result.tag = "EXPLAIN"
    #expect(throws: DataResultProfile.Failure.invalid) { try DataResultChart(result, column: 0, mode: .line) }
}

@Test func a4642_zeroBaselineAndConstantOrExtremeSamplesStayFinite() throws {
    let extreme = String(Double.greatestFiniteMagnitude)
    let chart = try DataResultChart(a4642Result(["-" + extreme, "0", extreme]), column: 0, mode: .bars)
    #expect(chart.points.map(\.y) == [0, 0.5, 1] && chart.zero == 0.5)
    for value in ["-7", "0", "8"] {
        let result = a4642Result([value, value])
        let line = try DataResultChart(result, column: 0, mode: .line)
        let bars = try DataResultChart(result, column: 0, mode: .bars)
        #expect(line.points.map(\.y) == [0.5, 0.5])
        let baseline = try #require(bars.zero)
        let point = try #require(bars.points.first)
        let delta = point.y - baseline
        #expect(delta == (value == "-7" ? -1.0 : value == "0" ? 0 : 1))
    }
}

@MainActor private func a4642Visit(_ run: @MainActor (DataModel, A923Host, Connection) async throws -> Void) async throws {
    let calls = DataRequests()
    let model = calls.model
    model.connections = DataSample.connections
    try await calls.openBrowser()
    model.show(.console)
    model.sql = "SELECT 1"
    model.console = a4642Result(["-372849", "2.5", "884521"])
    let host = A923Host()
    let link = try await a923Connect(host)
    model.explainConnection = { link }
    do {
        try await run(model, host, link)
        #expect(calls.bodies.isEmpty && model.statements.isEmpty)
        #expect(await host.commands.isEmpty)
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

@MainActor @Test func a4642_rejectsCancelledHiddenReconnectedOrReplacedResults() async throws {
    try await a4642Visit { model, host, link in
        let source = try #require(DataResultProfile.Source(model, visit: UUID()))
        let request = DataResultProfile.Request(source: source, column: 0)
        let reading = try await request.read(model) { true }
        let generation = try #require(reading.generation)
        let cancelled = Task { @MainActor in
            try await request.chart(model, generation: generation, mode: .line) { true }
        }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        await #expect(throws: DataResultProfile.Failure.changed) {
            try await request.chart(model, generation: generation, mode: .line) { false }
        }
        await host.cut(1)
        try await a923Until("the replacement connection is ready") {
            guard let current = await link.chatActionGeneration else { return false }
            return current != generation
        }
        await #expect(throws: DataResultProfile.Failure.changed) {
            try await request.chart(model, generation: generation, mode: .line) { true }
        }
        let fresh = try await request.read(model) { true }
        let epoch = try #require(fresh.generation)
        model.console = a4642Result(["-372849", "2.5", "884521"])
        await #expect(throws: DataResultProfile.Failure.changed) {
            try await request.chart(model, generation: epoch, mode: .line) { true }
        }
    }
}

@MainActor @Test func a4642_mountedChartRequiresExplicitClickAndRetiresOnSelectionAndTabChanges() async throws {
    try await a4642Visit { model, _, _ in
        let app: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = app.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }
        let root = NSHostingView(rootView: DataConsoleView(model: model, sizes: DataConsoleSplit(defaults: MemoryDefaults())))
        let window = host(root, size: NSSize(width: 980, height: 780))
        defer { window.close() }
        @MainActor func node(_ id: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var visited = Set<ObjectIdentifier>()
            while let item = stack.popLast() {
                guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == id || item.accessibilityLabel?() == id { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ id: String) async throws {
            try await a923Until("ready for " + id) { node(id)?.isAccessibilityEnabled?() == true }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }

        let toggle = "data.profile.chart"
        let plot = "data.chart.plot"
        try await press("data.profile.column.0")
        try await a923Until("the local chart option") { node(toggle) != nil }
        #expect(node(plot) == nil)
        try await press(toggle)
        try await a923Until("the first line") { node(plot)?.accessibilityLabel?()?.contains("Line by row") == true }
        try await press("data.chart.bars")
        try await a923Until("the loaded bars") { node(plot)?.accessibilityLabel?()?.contains("Bars by row") == true }
        try await press("data.profile.column.1")
        try await a923Until("a different column needs its own opt-in") { node(toggle) != nil && node(plot) == nil }
        try await press(toggle)
        try await a923Until("the second column") { node(plot)?.accessibilityLabel?()?.contains("Y column 2") == true }
        try await press("History")
        try await a923Until("tab retires the chart") { node(plot) == nil && node(toggle) == nil }
        try await press("Results")
        try await a923Until("return to uncharted results") { node("data.profile.column.0") != nil && node(toggle) == nil }
        #expect(!window.isVisible)
    }
}
