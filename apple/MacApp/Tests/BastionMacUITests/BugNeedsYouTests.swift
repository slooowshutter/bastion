import BastionKit
import Testing

@testable import BastionMacUI

// Bugs of "Needs you" found in the clean-up of 12 Dec 2026.

/// The hosts of A2207's test row, with one agent asking beside it.
@MainActor
private func bugOneRequest(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var hosts = a2207Own(chips, box)
    let ask = a959Chat("c-ask", "w-alpha", minutesAgo: 2)
    hosts[0].work.chats = [ask]
    box.states = ["c-ask": a959Asking(ask, said: "I will run the tests.", [a959Request("req-a")])]
    return hosts
}

@MainActor @Test func bug_answeringARequestKeepsTheTestRowBesideItArmed() async throws {
    let box = A959States()
    let host = try await A929Host()
    let bench = try A2207Bench(box, connection: host.connection, hosts: bugOneRequest)
    bench.window.connect(host.connection)
    let model = bench.model
    do {
        let ask = try bench.item("c-ask")
        let askKey = try #require(ask.frontKey)
        let test = try #require(bench.work.tests.first)
        try await bench.drawn(askKey)
        try await bench.armed(test.id, box)
        #expect(model.perform(try bench.button(ask, "Allow").action, for: ask))
        #expect(model.needsYou.shown[test.id] != nil, "answering a request drops the test row's card")
        #expect(model.needsYouArmed(test.id))
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}
