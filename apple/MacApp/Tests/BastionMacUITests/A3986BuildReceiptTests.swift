import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3986_onlyTheOriginalReceiptVisitMayLookUpItsAsk() async throws {
    let count = Shared(0)
    let id = BastionID.make()
    try await withFixApp(answer: { request in
        guard case .listAsks = request.body else { return nil }
        count.change { $0 += 1 }
        var result = BNAsks()
        result.asks = [.with { $0.askID = id }]
        return .asks(result)
    }) { app, _ in
        let host = "rec-box"
        let target = try #require(LiveMachineTarget.resolve(host, in: app))
        let generation = try #require(app.dashboardGeneration(host))
        func receipt(_ visit: Int) -> DashboardBuildReceipt {
            DashboardBuildReceipt(
                source: .idea(.init(hostID: host, id: BastionID.make())),
                askID: id, created: 23, project: BastionID.make(), projectCreated: 10,
                agent: "claude", workspace: "", chat: "",
                connection: ObjectIdentifier(target.connection), generation: visit)
        }
        let current = receipt(generation)
        do {
            _ = try await receipt(generation + 1).lookup(in: app) { true }
            Issue.record("Accepted a different host generation")
        } catch ConnectionError.stopped {}
        do {
            _ = try await current.lookup(in: app) { false }
            Issue.record("Read after leaving")
        } catch ConnectionError.stopped {}
        #expect(count.value == 0)
        do {
            _ = try await current.lookup(in: app) { count.value == 0 }
            Issue.record("Returned after leaving")
        } catch ConnectionError.stopped {}
        #expect(count.value == 1)
        let result = try await current.lookup(in: app) { true }
        #expect(result.asks.map(\.askID) == [id])
        #expect(count.value == 2)
    }
}
