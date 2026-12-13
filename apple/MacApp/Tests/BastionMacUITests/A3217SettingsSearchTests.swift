import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3217_dockBadgeAndMiddleClickHaveDistinctSearchTerms() {
    let model = SettingsModel(style: StyleModel(defaults: MemoryDefaults()))
    model.query = "middle click"
    #expect(model.results?.flatMap(\.rows).map(\.label) == ["Close a panel tab"])
    model.query = "panel tab"
    #expect(model.results?.flatMap(\.rows).contains { $0.label == "Close a panel tab" } == true)
    model.query = "Dock"
    #expect(model.results?.flatMap(\.rows).map(\.label) == ["Count on the Dock icon"])
}
