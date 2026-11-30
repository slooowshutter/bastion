import Foundation
import Testing

@testable import BastionKit

// Card A976b. Each token store has its own serial queue. A read that waits
// (a Keychain prompt) holds the reads of its own store, one prompt at a
// time, and never those of another store: in the whole suite one test's
// held read stopped another test's read from ever starting.

/// A store with a queue of its own whose reads of `held` wait until
/// `release()`, which every test calls (also in a `defer`); 30 minutes is
/// only a net (card A976d: under load a read can begin late). It notes when
/// each read begins and ends.
private final class A976bStore: TokenStore, @unchecked Sendable {
    let tokenQueue = TokenQueue()
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private let held: String?
    private var log: [String] = []

    init(holding held: String? = nil) {
        self.held = held
    }

    var events: [String] { lock.withLock { log } }

    func release() { gate.signal() }

    func token(forHost hostID: String) throws -> String? {
        lock.withLock { log.append("begin \(hostID)") }
        if hostID == held { _ = gate.wait(timeout: .now() + 1800) }
        lock.withLock { log.append("end \(hostID)") }
        return "token of \(hostID)"
    }

    func setToken(_ token: String?, forHost hostID: String) throws {}
}

/// Waits until `condition` holds, looking every 5 ms. Gives up only after
/// `seconds` and 200 looks, as `waitUntil` of the Mac app's tests: under the
/// load of a full run each look can come late.
private func a976bUntil(_ what: String, seconds: Double = 30, _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    var looks = 0
    while !condition() {
        looks += 1
        guard ContinuousClock.now < deadline || looks < 200 else {
            Issue.record("not in \(seconds) seconds and 200 looks: \(what)")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

@Test func a976b_aHeldReadOfOneStoreLeavesAnotherStoreFree() async throws {
    let held = A976bStore(holding: "h1")
    let other = A976bStore()
    defer { held.release() }

    let waiting = Task { try await held.readToken(forHost: "h1") }
    try await a976bUntil("the read of the first store began") { held.events.contains("begin h1") }
    #expect(held.events == ["begin h1"], "the read waits")

    // The other store reads at once, while the first one's read still waits.
    #expect(try await other.readToken(forHost: "h2") == "token of h2")
    #expect(other.events == ["begin h2", "end h2"])
    #expect(held.events == ["begin h1"], "the first read still waits")

    held.release()
    #expect(try await waiting.value == "token of h1")
}

@Test func a976b_theReadsOfOneStoreGoOneAtATime() async throws {
    let store = A976bStore(holding: "h1")
    let other = A976bStore()
    defer { store.release() }

    let first = Task { try await store.readToken(forHost: "h1") }
    try await a976bUntil("the first read began") { store.events.contains("begin h1") }
    #expect(store.events == ["begin h1"], "the first read waits")
    let second = Task { try await store.readToken(forHost: "h2") }
    // A read of another store runs to its end in that time.
    #expect(try await other.readToken(forHost: "h3") == "token of h3")

    store.release()
    #expect(try await first.value == "token of h1")
    #expect(try await second.value == "token of h2")
    // The second read began only once the first one ended: one prompt at a time.
    #expect(store.events == ["begin h1", "end h1", "begin h2", "end h2"])
}

@Test func a976b_copiesOfAStoreShareItsQueue() {
    let store = KeychainTokenStore(service: "com.marclamy.bastion.tests.a976b")
    let copy = store
    #expect(copy.tokenQueue === store.tokenQueue)
    #expect(KeychainTokenStore(service: "com.marclamy.bastion.tests.a976b").tokenQueue !== store.tokenQueue)
}
