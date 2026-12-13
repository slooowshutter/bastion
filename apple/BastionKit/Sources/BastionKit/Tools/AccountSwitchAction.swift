import Foundation
import Observation
import os

/// State for one organization row. The switch itself always follows the
/// live organization, even when a command reply arrives before its event.
@MainActor @Observable
public final class AccountSwitchAction {
    public struct Target: Equatable {
        public let hostID: String
        public let machine: String
        public let connection: Connection
        public let policy: AccountSwitch

        public init(hostID: String, machine: String, connection: Connection, policy: AccountSwitch) {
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
            message = "Connect to an up-to-date Mac to change account switching."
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
            _ = try await choice.connection.setAccountChange(choice.policy, generation: live)
            guard attempt == id else { return }
            guard !Task.isCancelled, current() == choice else { clear(); return }
            message = "Waiting for \(choice.machine) to confirm account switching."
        } catch {
            Logger(subsystem: "com.marclamy.bastion", category: "account-switching")
                .error("Account switching could not be confirmed: \(String(describing: error), privacy: .private)")
            guard attempt == id else { return }
            guard !Task.isCancelled, current() == choice else { clear(); return }
            busy = false
            message = "Couldn’t confirm the change on \(choice.machine). Check the connection and the current order before trying again."
        }
    }
}
