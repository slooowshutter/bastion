import Foundation
import Testing

@testable import BastionKit

// Card A976. The app reads and writes tokens through `readToken` and
// `writeToken`: the store runs on the token queue, never on the caller's
// thread, and its answer and its errors come back as they were.

private struct A976Refused: Error, Equatable {
    var status: Int32
}

/// A store in memory that notes the thread of each call. `failing`: each
/// call throws, as the Keychain does when the person denies its prompt.
private final class A976Store: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    private var onMain: [Bool] = []
    private let failing: Bool

    init(failing: Bool = false) {
        self.failing = failing
    }

    var callsOnMain: [Bool] { lock.withLock { onMain } }

    func token(forHost hostID: String) throws -> String? {
        try lock.withLock {
            onMain.append(Thread.isMainThread)
            if failing { throw A976Refused(status: -128) }
            return tokens[hostID]
        }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        try lock.withLock {
            onMain.append(Thread.isMainThread)
            if failing { throw A976Refused(status: -128) }
            tokens[hostID] = token
        }
    }
}

@MainActor
@Test func a976_readsAndWritesRunOffTheMainThread() async throws {
    let store = A976Store()
    #expect(try await store.readToken(forHost: "h1") == nil)
    try await store.writeToken("first", forHost: "h1")
    #expect(try await store.readToken(forHost: "h1") == "first")
    try await store.writeToken(nil, forHost: "h1")
    #expect(try await store.readToken(forHost: "h1") == nil, "nil removes the token")
    #expect(store.callsOnMain == [false, false, false, false, false], "\(store.callsOnMain)")
}

@MainActor
@Test func a976_theErrorOfTheStoreComesBackAsItWas() async throws {
    let store = A976Store(failing: true)
    await #expect(throws: A976Refused(status: -128)) { try await store.readToken(forHost: "h1") }
    await #expect(throws: A976Refused(status: -128)) { try await store.writeToken("x", forHost: "h1") }
    #expect(store.callsOnMain == [false, false])
}
