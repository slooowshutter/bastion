import Foundation
import Testing

@testable import BastionKit

// Card A977. "Connect again" of a host that is down: `dialNow` ends the wait
// of the run loop before its next try, so it dials at once; `stop` still
// ends a long wait at once.

private struct A977Down: Error {}

/// Counts the dials. Every dial fails: the host is down.
private actor A977Dials {
    private(set) var count = 0
    func add() { count += 1 }
}

private struct A977DownDialer: TransportDialer {
    let dials: A977Dials
    func dial() async throws -> any Transport {
        await dials.add()
        throw A977Down()
    }
}

/// A wait of an hour after the first failed try.
private func a977Connection(_ dials: A977Dials) -> Connection {
    Connection(
        dialer: A977DownDialer(dials: dials), credentials: Credentials(deviceID: "device-a977", token: "", build: "test"),
        timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 3600]))
}

/// Waits until `condition` holds, looking every 5 ms. Gives up only after
/// `seconds` and 200 looks, as `waitUntil` of the Mac app's tests: under the
/// load of a full run each look can come late.
private func a977Until(_ what: String, seconds: Double = 30, _ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    var looks = 0
    while !(await condition()) {
        looks += 1
        guard ContinuousClock.now < deadline || looks < 200 else {
            Issue.record("not in \(seconds) seconds and 200 looks: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

@Test(.timeLimit(.minutes(1))) func a977_dialNowEndsTheWaitBeforeTheNextTry() async throws {
    let dials = A977Dials()
    let connection = a977Connection(dials)
    await connection.start()
    // The first try failed: the run loop waits an hour now (it notes the failure, then waits, with no step between).
    try await a977Until("the first try failed") { await connection.lastFailure != nil }
    #expect(await dials.count == 1)

    await connection.dialNow()
    try await a977Until("the second try came at once") { await dials.count == 2 }
    await connection.stop()
}

@Test(.timeLimit(.minutes(1))) func a977_stopEndsALongWaitAtOnce() async throws {
    let dials = A977Dials()
    let connection = a977Connection(dials)
    await connection.start()
    try await a977Until("the first try failed") { await connection.lastFailure != nil }
    // `stop` returns when the run loop is over: not an hour later.
    await connection.stop()
    #expect(await dials.count == 1)
    // With no wait on its way, `dialNow` does nothing.
    await connection.dialNow()
    #expect(await dials.count == 1)
}
