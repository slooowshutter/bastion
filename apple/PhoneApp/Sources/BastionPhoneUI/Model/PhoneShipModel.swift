import BastionKit
import Foundation
import os

// The Ship sheet on the model: the `git:` stream of the workspaces it shows, and the commands of its pull request
// (CONTRACTS-6.md 5.2, 5.3 and 5.7).

private let shipLog = Logger(subsystem: "com.marclamy.bastion", category: "ship")

/// One workspace on one record: two records may hold the same workspace ID (one Mac paired twice).
struct PhoneGitKey: Hashable, Sendable {
    var recordID: String
    var workspaceID: String
}

/// What the `git:` stream of a workspace said last.
struct PhoneGit: Equatable, Sendable {
    /// Nil until the first state.
    var state: BNGitState?
    /// Why the host ended the stream; nil while it runs.
    var ended: String?
}

extension PhoneModel {
    /// Follows the `git:` stream of a workspace while a screen shows it. Each `watchGit` is ended by one
    /// `unwatchGit`; the stream is unsubscribed when the last watcher leaves. The connection subscribes again after
    /// each reconnect, and a new connection of the record is told in `connect`.
    func watchGit(_ key: PhoneGitKey) {
        gitWatchers[key, default: 0] += 1
        guard gitWatchers[key] == 1 else { return }
        // A new subscription must wait for its own reset, even on the same connection.
        gits[key] = nil
        queue(ofRecord: key.recordID)?.send(.watchGit(key.workspaceID))
    }

    func unwatchGit(_ key: PhoneGitKey) {
        guard let count = gitWatchers[key] else { return }
        if count > 1 {
            gitWatchers[key] = count - 1
            return
        }
        gitWatchers[key] = nil
        queue(ofRecord: key.recordID)?.send(.unwatchGit(key.workspaceID))
    }

    /// The workspaces of `recordID` that a screen watches: a new connection of the record subscribes them.
    func watchedGits(of recordID: String) -> [String] {
        gitWatchers.keys.filter { $0.recordID == recordID }.map(\.workspaceID)
    }

    /// Keep the subscribers. A reconnect gives each of them a new whole branch.
    func invalidateWatchedGit(of recordID: String) {
        for key in gitWatchers.keys where key.recordID == recordID {
            gits[key] = nil
        }
    }

    /// One event of the `git:` streams of a record. A workspace that no screen watches any more is dropped.
    func received(_ event: GitStreamEvent, recordID: String) {
        switch event {
        case .state(let workspaceID, let state):
            let key = PhoneGitKey(recordID: recordID, workspaceID: workspaceID)
            guard gitWatchers[key] != nil else { return }
            gits[key] = PhoneGit(state: state, ended: nil)
        case .ended(let workspaceID, let code, let message):
            let key = PhoneGitKey(recordID: recordID, workspaceID: workspaceID)
            shipLog.error("the git stream of a workspace ended: \(String(describing: code), privacy: .public) \(message, privacy: .public)")
            guard gitWatchers[key] != nil else { return }
            gitWatchers[key] = nil
            gits[key, default: PhoneGit()].ended = message.isEmpty ? "The host stopped telling the state of this branch." : message
        }
    }

    // MARK: The commands (each throws a `PhoneCreateError` that names the host)

    func readPullRequest(_ key: PhoneGitKey) async throws -> BNPullRequestDetails {
        try await ship(key, "read_pull_request") { try await $0.readPullRequest(workspaceID: key.workspaceID) }
    }

    func refreshPullRequest(_ key: PhoneGitKey) async throws {
        _ = try await ship(key, "refresh_pull_request") { try await $0.refreshPullRequest(workspaceID: key.workspaceID) }
    }

    func mergePullRequest(_ key: PhoneGitKey, method: BNMergeMethod) async throws -> BNPullRequest {
        try await ship(key, "merge_pull_request") { try await $0.mergePullRequest(workspaceID: key.workspaceID, method: method) }
    }

    /// A push keeps the `CommandError` of the host: its code alone offers "Push with force" (5.2).
    func pushBranch(_ key: PhoneGitKey, force: Bool) async throws {
        guard let connection = connection(ofRecord: key.recordID) else { throw notConnected(key.recordID) }
        do {
            _ = try await connection.pushBranch(workspaceID: key.workspaceID, force: force)
        } catch {
            shipLog.error("push_branch failed: \(String(describing: error), privacy: .public)")
            if error is CommandError { throw error }
            throw failure(error, on: key.recordID)
        }
    }

    func createPullRequest(_ key: PhoneGitKey, title: String, body: String, draft: Bool) async throws -> BNPullRequest? {
        try await ship(key, "create_pull_request") {
            try await $0.createPullRequest(workspaceID: key.workspaceID, title: title, body: body, draft: draft)
        }
    }

    private func ship<T: Sendable>(_ key: PhoneGitKey, _ name: String, _ run: @Sendable (Connection) async throws -> T) async throws -> T {
        guard let connection = connection(ofRecord: key.recordID) else { throw notConnected(key.recordID) }
        do {
            return try await run(connection)
        } catch {
            shipLog.error("\(name, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            throw failure(error, on: key.recordID)
        }
    }
}
