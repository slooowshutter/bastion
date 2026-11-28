import Darwin
import Foundation
import Testing

@testable import BastionKit

// Card A976c. A token read or write made on an actor stays on that actor up
// to the store's queue: before it, no step needs a thread of Swift's pool,
// which other work can hold for minutes (the full suite did, and the read
// never began). The proof holds no thread of anyone: the calls run in a task
// whose preferred executor counts every job sent to it, where a step off the
// caller's actor goes. Card A976d: the count is noted just before each call,
// and the store notes it when its work begins: no job may come between. (A
// count of the whole task was flaky: the return of a continuation costs a
// job, or none when the queue answers before the task reaches its `await`.)

/// A task executor that counts its jobs and runs them on a queue of its own.
@available(macOS 15.0, iOS 18.0, *)
private final class A976cCountingExecutor: TaskExecutor, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.marclamy.bastion.tests.a976c")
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

/// Tokens in memory, with no queue of their own. Each call notes the count
/// of `jobs` when its work begins.
private final class A976cStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    private var noted: [Int] = []
    private let jobs: @Sendable () -> Int

    init(jobs: @escaping @Sendable () -> Int) {
        self.jobs = jobs
    }

    /// The count at the beginning of each call's work, in order.
    var atWork: [Int] { lock.withLock { noted } }

    func token(forHost hostID: String) throws -> String? {
        let now = jobs()
        return lock.withLock {
            noted.append(now)
            return tokens[hostID]
        }
    }

    func setToken(_ token: String?, forHost hostID: String) throws {
        let now = jobs()
        lock.withLock {
            noted.append(now)
            tokens[hostID] = token
        }
    }
}

/// The write and the read, from a step off the caller's actor: the control.
@concurrent private func a976cElsewhere(_ store: A976cStore) async throws -> String? {
    try await store.writeToken("first", forHost: "h1")
    return try await store.readToken(forHost: "h1")
}

@MainActor
@Test func a976c_aReadOnTheMainActorTakesNoStepOffIt() async throws {
    guard #available(macOS 15.0, iOS 18.0, *) else { return }
    // The write and the read of the app, on the main actor.
    let watched = A976cCountingExecutor()
    let store = A976cStore { watched.jobs }
    let (before, token) = try await Task(executorPreference: watched) { @Sendable @MainActor in
        var before = [watched.jobs]
        try await store.writeToken("first", forHost: "h1")
        before.append(watched.jobs)
        let token = try await store.readToken(forHost: "h1")
        return (before, token)
    }.value
    #expect(token == "first")
    #expect(store.atWork == before, "a step of the write or the read left the main actor: \(store.atWork), before the calls \(before)")

    // The control: the same calls, entered from a step off the main actor, see that step.
    let control = A976cCountingExecutor()
    let elsewhere = A976cStore { control.jobs }
    let (entered, again) = try await Task(executorPreference: control) { @Sendable @MainActor in
        let entered = control.jobs
        let again = try await a976cElsewhere(elsewhere)
        return (entered, again)
    }.value
    #expect(again == "first")
    #expect((elsewhere.atWork.first ?? 0) > entered, "the count sees a step off the main actor: \(elsewhere.atWork), before the call \(entered)")
}
