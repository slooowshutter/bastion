import BastionKit
@testable import BastionMacUI
import Foundation
import Testing

@MainActor @Test func a3110_sqliteHistoryIsLocalToItsWorkspace() {
    let history = DataHistory(url: nil)
    func database(_ workspace: String) -> DataModel {
        let model = DataModel(hostID: "mac", hostName: "This Mac", workspaceID: workspace, history: history) {
            try DataSample.answer($0)
        }
        model.connections = [DataSample.sqlite]
        model.selectedID = DataSample.sqlite.connectionID
        model.browsing = true
        model.page = .console
        return model
    }
    let first = database("first")
    let second = database("second")
    first.run("SELECT 1")
    second.run("SELECT 2")
    #expect(first.statements == ["SELECT 1"])
    #expect(second.statements == ["SELECT 2"])
    #expect(database("first").statements == ["SELECT 1"])
}

@MainActor @Test func a3110_invalidSelectionsStayOutOfHistoryAndOffTheWire() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let full = String(repeating: "x", count: Limits.dataSqlMaxBytes)
    let padded = String(repeating: " ", count: Limits.maxMessageFrame - 2) + "1"
    for sql in ["SELECT \0", full + "é", padded, padded + "1"] {
        model.error = nil
        model.sql = sql
        model.run(sql)
        #expect(model.error != nil && !model.busy && model.sql == sql)
        #expect(model.statements.isEmpty)
    }
    let boundary = " \n" + full + "\n"
    model.run(boundary)
    try await spy.settled()
    #expect(model.statements == [boundary] && spy.bodies.count == 1)
    guard case .runDataQuery(let sent) = spy.bodies.first else { Issue.record("Missing query"); return }
    #expect(sent.sql == boundary)
}

@MainActor @Test func a3110_stopIdentifiesThePreviousResultAndClearsItsErrorMarker() async throws {
    let spy = DataRequests()
    try await spy.openBrowser()
    let model = spy.model
    model.show(.console)
    let source = try #require(DataStatement(DataSample.invalidQuery, selection: NSRange(location: 0, length: 0)))
    spy.respond = { _ in .dataResult(DataSample.failure) }
    model.run(source.sql, source: source)
    try await spy.settled()
    #expect(model.consoleStatement != nil)
    model.run("SELECT 1")
    model.stop()
    #expect(model.error?.contains("previous result") == true && !model.isRunning)
    #expect(model.console == DataSample.failure && model.consoleStatement == nil)
}
