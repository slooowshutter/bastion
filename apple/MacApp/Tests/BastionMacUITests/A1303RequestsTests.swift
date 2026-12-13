import BastionKit
@testable import BastionMacUI
import Testing

@MainActor @Test func a1303_structureLoadsOnDemandAndLinksOpenRows() async throws {
    let spy = DataRequests()
    try await spy.opened("fights")
    let model = spy.model
    #expect(model.structure == nil && spy.bodies.count == 1)
    model.show(.structure)
    model.show(.structure)
    try await spy.settled()
    #expect(spy.bodies.count == 2)
    guard case .readDataStructure(let read) = spy.bodies.last else { Issue.record("Missing structure"); return }
    #expect(read.name == "fights" && read.namespace == "public")
    let link = try #require(model.structure?.keysOut.first)
    model.showTable(namespace: link.toNamespace, name: link.toName)
    try await spy.settled()
    #expect(model.page == .rows && model.object?.name == link.toName)
    #expect(spy.reads.last?.name == link.toName)
}

@MainActor @Test func a1303_consoleWaitsUntilRunAndKeepsStatementErrors() async throws {
    let spy = DataRequests()
    let model = spy.model
    try await spy.openBrowser()
    model.show(.console)
    model.sql = DataSample.query
    #expect(spy.bodies.isEmpty)
    model.run(model.sql)
    try await spy.settled()
    #expect(model.console == DataSample.result)
    #expect(model.history.statements(host: model.hostID, connection: model.selectedID) == [DataSample.query])
    spy.respond = { _ in .dataResult(DataSample.failure) }
    model.run("SELECT missing")
    try await spy.settled()
    #expect(model.console?.hasError == true && model.console?.error.position != 0)
    #expect(spy.bodies.count == 2)
}

@MainActor @Test func a1303_stopAndLeavingConsoleStopTheSubmittedRun() async throws {
    for leave in [false, true] {
        let spy = DataRequests()
        let model = spy.model
        var delayed: CheckedContinuation<Void, Never>?
        spy.respond = { body in
            if case .runDataQuery = body { await withCheckedContinuation { delayed = $0 } }
            return try DataSample.answer(body)
        }
        try await spy.openBrowser()
        model.show(.console)
        model.run(DataSample.query)
        try await spy.wait { delayed != nil }
        if leave { model.show(.rows) } else { model.stop() }
        try await spy.wait { spy.bodies.count == 2 }
        delayed?.resume()
        guard case .runDataQuery(let query) = spy.bodies.first else { Issue.record("Missing query"); return }
        #expect(spy.bodies.last == .stopDataRun(.with { $0.runID = query.runID }))
        #expect(!model.isRunning && model.console == nil)
    }
}
