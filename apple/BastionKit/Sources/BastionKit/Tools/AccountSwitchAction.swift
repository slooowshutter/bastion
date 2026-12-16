import Foundation
import Observation
import os

public protocol UsageLimitPolicy: Equatable, Sendable {
    var automatic: Bool { get }
    var action: String { get }
    func confirmation(on machine: String) -> String
    func apply(on connection: Connection, generation: Int) async throws
    func confirmsChange(from previous: Self) -> Bool
}

extension UsageLimitPolicy {
    public func confirmsChange(from previous: Self) -> Bool { false }
}

extension AccountSwitch: UsageLimitPolicy {
    public func apply(on connection: Connection, generation: Int) async throws {
        _ = try await connection.setAccountChange(self, generation: generation)
    }
}

extension UsageWait: UsageLimitPolicy {
    public func apply(on connection: Connection, generation: Int) async throws {
        guard canChangeRestart else { throw CommandError(code: .failedPrecondition, message: "Check the latest wait.") }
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
        private let revision: Int?
        private let epoch: UInt32?

        public init(hostID: String, machine: String, connection: Connection, policy: Policy,
                    revision: Int? = nil, epoch: UInt32? = nil) {
            self.hostID = hostID
            self.machine = machine
            self.connection = connection
            self.policy = policy
            self.revision = revision
            self.epoch = epoch
        }

        fileprivate func sameHost(as other: Target) -> Bool {
            hostID == other.hostID && machine.utf8.elementsEqual(other.machine.utf8) && connection === other.connection
                && revision == other.revision && epoch == other.epoch
        }

        public static func == (left: Target, right: Target) -> Bool {
            left.sameHost(as: right) && left.policy == right.policy
        }
    }

    public private(set) var target: Target?
    private var generation: Int?
    private var attempt: UUID?
    private var sentOn: Int?
    private var observed: Target?
    private var accepted = false
    public private(set) var confirmed: Target?
    public private(set) var message: String?
    public private(set) var failureCode: BNErrorCode?
    public private(set) var busy = false
    public var prepared: Bool { generation != nil }

    public init() {}

    public func prepare(_ choice: Target, current: () -> Target?) async -> Bool {
        guard !busy, !prepared, !choice.hostID.isEmpty,
              !choice.machine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              current() == choice, !Task.isCancelled else { return false }
        clear()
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
        if current == target && observed == nil { return }
        guard let current, let target, let sentOn, current.sameHost(as: target),
              current.policy.confirmsChange(from: target.policy), observed == nil || observed == current
        else { clear(); return }
        // The stream and the successful reply can arrive in either order.
        // A stream change alone might come from a different controller.
        guard accepted else { observed = current; return }
        clear()
        self.target = current
        let id = UUID()
        attempt = id
        Task {
            let live = await current.connection.chatActionGeneration
            guard self.attempt == id else { return }
            guard live == sentOn else { self.clear(); return }
            self.confirmed = current
        }
    }

    private func clear() {
        attempt = nil
        generation = nil
        target = nil
        sentOn = nil
        observed = nil
        accepted = false
        confirmed = nil
        message = nil
        failureCode = nil
        busy = false
    }

    public func confirm(current: () -> Target?) async {
        guard let choice = target, let live = generation, let id = attempt, !busy else { return }
        generation = nil
        guard !Task.isCancelled, current() == choice else { clear(); return }
        busy = true
        sentOn = live
        do {
            try await choice.policy.apply(on: choice.connection, generation: live)
            guard attempt == id else { return }
            guard !Task.isCancelled else { clear(); return }
            accepted = true
            let next = current()
            guard next == choice && observed == nil else { updated(next); return }
            message = "Waiting for \(choice.machine) to confirm this setting."
        } catch {
            Logger(subsystem: "com.marclamy.bastion", category: "account-switching")
                .error("Limit setting could not be confirmed: \(String(describing: error), privacy: .private)")
            guard attempt == id else { return }
            guard !Task.isCancelled, current() == choice, observed == nil else { clear(); return }
            sentOn = nil
            busy = false
            failureCode = (error as? CommandError)?.code
            message = "Couldn’t confirm the change on \(choice.machine). Check the connection and the current setting before trying again."
        }
    }
}
