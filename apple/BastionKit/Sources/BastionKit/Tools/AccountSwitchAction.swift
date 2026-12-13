import Foundation
import Observation
import os

public protocol UsageLimitPolicy: Equatable, Sendable {
    var automatic: Bool { get }
    var action: String { get }
    func confirmation(on machine: String) -> String
    func apply(on connection: Connection, generation: Int) async throws
}

extension AccountSwitch: UsageLimitPolicy {
    public func apply(on connection: Connection, generation: Int) async throws {
        _ = try await connection.setAccountChange(self, generation: generation)
    }
}

extension UsageWait: UsageLimitPolicy {
    public func apply(on connection: Connection, generation: Int) async throws {
        guard canChange else { throw CommandError(code: .failedPrecondition, message: "Check the latest wait.") }
        try await connection.checkedChatAction(request, generation: generation)
    }
}

public typealias UsageWaitAction = UsageChange<UsageWait>
public typealias AccountSwitchAction = UsageChange<AccountSwitch>

/// The switch follows the live host, even if a command reply arrives before its event.
@MainActor @Observable
public final class UsageChange<Policy: UsageLimitPolicy> {
    public struct Target: Equatable {
        public let hostID: String
        public let machine: String
        public let connection: Connection
        public let policy: Policy

        public init(hostID: String, machine: String, connection: Connection, policy: Policy) {
            self.hostID = hostID
            self.machine = machine
            self.connection = connection
            self.policy = policy
        }

        public static func == (left: Target, right: Target) -> Bool {
            left.hostID == right.hostID && left.machine == right.machine
                && left.connection === right.connection && left.policy == right.policy
        }
    }

    private var target: Target?
    private var generation: Int?
    private var attempt: UUID?
    public private(set) var message: String?
    public private(set) var busy = false
    public var prepared: Bool { generation != nil }

    public init() {}

    public func prepare(_ choice: Target, current: () -> Target?) async -> Bool {
        guard !busy, !prepared, !choice.hostID.isEmpty,
              !choice.machine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              current() == choice, !Task.isCancelled else { return false }
        let id = UUID()
        attempt = id
        target = choice
        busy = true
        message = nil
        let version = await choice.connection.connectionVersion
        let live = await choice.connection.chatActionGeneration
        guard id == attempt else { return false }
        busy = false
        guard current() == choice, !Task.isCancelled else { cancel(); return false }
        guard version == Limits.protocolVersion, let live else {
            message = "Connect to an up-to-date Mac to change this setting."
            return false
        }
        generation = live
        return true
    }

    public func cancel() {
        guard !busy else { return }
        clear()
    }

    public func updated(_ current: Target?) {
        if current != target { clear() }
    }

    private func clear() {
        attempt = nil
        generation = nil
        target = nil
        message = nil
        busy = false
    }

    public func confirm(current: () -> Target?) async {
        guard let choice = target, let live = generation, let id = attempt, !busy else { return }
        generation = nil
        guard !Task.isCancelled, current() == choice else { clear(); return }
        busy = true
        do {
            try await choice.policy.apply(on: choice.connection, generation: live)
            guard attempt == id else { return }
            guard !Task.isCancelled, current() == choice else { clear(); return }
            message = "Waiting for \(choice.machine) to confirm this setting."
        } catch {
            Logger(subsystem: "com.marclamy.bastion", category: "account-switching")
                .error("Limit setting could not be confirmed: \(String(describing: error), privacy: .private)")
            guard attempt == id else { return }
            guard !Task.isCancelled, current() == choice else { clear(); return }
            busy = false
            message = "Couldn’t confirm the change on \(choice.machine). Check the connection and the current setting before trying again."
        }
    }
}
