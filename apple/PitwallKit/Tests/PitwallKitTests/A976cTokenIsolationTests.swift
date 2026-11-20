import Darwin
import Foundation
import Testing

@testable import PitwallKit

// Card A976c. A token read or write made on an actor stays on that actor up
// to the store's queue: before it, no step needs a thread of Swift's pool,
// which other work can hold for minutes (the full suite did, and the read
// never began). The proof holds no thread of anyone: the calls run in a task
// whose preferred executor counts every job sent to it, where a step off the
// caller's actor goes. Swift's runtime also sends there the start of the
// task and the return of each continuation (measured: a bare continuation
// made on the main actor costs one job), so the count is compared with two
// bare continuations: the write and the read cost no more.

/// A task executor that counts its jobs and runs them on a queue of its own.
@available(macOS 15.0, iOS 18.0, *)
private final class A976cCountingExecutor: TaskExecutor, @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.pitwall.tests.a976c")
    private let lock = NSLock()
    private var count = 0

    var jobs: Int { lock.withLock { count } }

    func enqueue(_ job: consuming ExecutorJob) {
        lock.withLock { count += 1 }
        let job = UnownedJob(job)
        let executor = asUnownedTaskExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }
}

/// Tokens in memory, with no queue of their own.
private final class A976cStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func token(forHost hostID: String) throws -> String? { lock.withLock { tokens[hostID] } }
    func setToken(_ token: String?, forHost hostID: String) throws { lock.withLock { tokens[hostID] = token } }
}

/// The write and the read, from a step off the caller's actor: the control.
@concurrent private func a976cElsewhere(_ store: A976cStore) async throws -> String? {
    try await store.writeToken("first", forHost: "h1")
    return try await store.readToken(forHost: "h1")
}

@MainActor
@Test func a976c_aReadOnTheMainActorTakesNoStepOffIt() async throws {
    guard #available(macOS 15.0, iOS 18.0, *) else { return }
    // Two bare continuations made on the main actor, resumed from another queue.
    let baseline = A976cCountingExecutor()
    await Task(executorPreference: baseline) { @Sendable @MainActor in
        for _ in 0..<2 {
            await withCheckedContinuation(isolation: MainActor.shared) { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async { done.resume() }
            }
        }
    }.value

    // The write and the read of the app, on the main actor.
    let store = A976cStore()
    let watched = A976cCountingExecutor()
    let token = try await Task(executorPreference: watched) { @Sendable @MainActor in
        try await store.writeToken("first", forHost: "h1")
        return try await store.readToken(forHost: "h1")
    }.value
    #expect(token == "first")
    #expect(watched.jobs == baseline.jobs, "a step of the write or the read left the main actor: \(watched.jobs) jobs, \(baseline.jobs) for two continuations")

    // The control: the same calls from a step off the main actor cost more, so the count sees such a step.
    let control = A976cCountingExecutor()
    let again = try await Task(executorPreference: control) { @Sendable @MainActor in try await a976cElsewhere(A976cStore()) }.value
    #expect(again == "first")
    #expect(control.jobs > baseline.jobs, "the count sees a step off the main actor: \(control.jobs) jobs")
}
