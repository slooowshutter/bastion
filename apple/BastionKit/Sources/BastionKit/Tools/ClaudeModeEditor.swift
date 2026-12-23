import Foundation
import Observation
import os

/// One usage visit. A mode change has no organization event, so confirm it
/// with a separate read on the connection that acknowledged the write.
@MainActor @Observable
public final class ClaudeModeEditor {
    public typealias Target = UsageChange<ClaudePreference>.Target
    public enum Mode: String, Sendable {
        case ordered
        case mostRoom = "most-room"
    }

    private var target: Target?
    private var checked: BNClaudeNewChatMode?
    private var generation: Int?
    private var attempt: UUID?
    private var notice: String?

    public init() {}

    public var busy: Bool { attempt != nil }

    public func mode(for target: Target) -> Mode? {
        guard self.target == target, let checked else { return nil }
        return Mode(rawValue: checked.mode)
    }

    public func message(for target: Target) -> String? {
        self.target == target ? notice : nil
    }

    public func clear() {
        attempt = nil
        target = nil
        checked = nil
        generation = nil
        notice = nil
    }

    public func check(_ target: Target, current: @escaping @MainActor () -> Target?) async {
        await update(target, choosing: nil, current: current)
    }

    public func select(_ mode: Mode, for target: Target, current: @escaping @MainActor () -> Target?) async {
        guard let previous = self.mode(for: target), previous != mode else { return }
        await update(target, choosing: mode, current: current)
    }

    private func update(_ choice: Target, choosing mode: Mode?, current: @MainActor () -> Target?) async {
        guard !busy, !Task.isCancelled, choice.policy.first,
              !choice.machine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard current() == choice else {
            if target == choice { clear() }
            return
        }
        if mode == nil { clear() }
        let id = UUID()
        attempt = id
        target = choice
        notice = nil
        defer { if attempt == id { attempt = nil } }

        @MainActor func active() -> Bool {
            guard attempt == id else { return false }
            guard !Task.isCancelled, current() == choice else { clear(); return false }
            return attempt == id
        }

        do {
            let live = await choice.connection.chatActionGeneration
            guard active() else { return }
            guard let live else { throw ConnectionError.stopped }
            if let mode {
                guard generation == live, let checked else { throw ConnectionError.stopped }
                try await choice.connection.setClaudeNewChatMode(
                    mode, for: choice.policy, replacing: checked, generation: live, expectedHostID: choice.hostID)
                guard active() else { return }
            }
            let reply = try await choice.connection.readClaudeNewChatMode(
                for: choice.policy, generation: live, expectedHostID: choice.hostID)
            guard active() else { return }
            guard await choice.connection.chatActionGeneration == live else { throw ConnectionError.stopped }
            guard active() else { return }
            if let mode {
                guard reply.mode == mode.rawValue, !reply.revision.isEmpty, reply.revision != checked?.revision else {
                    throw CommandError(code: .failedPrecondition, message: "The Mac did not confirm the new mode.")
                }
                let label = mode == .mostRoom ? "Automatic" : "account order"
                notice = "\(choice.policy.owner.name) on \(choice.machine) now uses \(label) for new Claude chats."
            }
            checked = reply
            generation = live
        } catch {
            Logger(subsystem: "com.marclamy.bastion", category: "account-switching")
                .error("New chat mode could not be confirmed: \(String(describing: error), privacy: .private)")
            guard active() else { return }
            checked = nil
            generation = nil
            notice = "Couldn’t confirm the setting for new Claude chats. Check the connection and the setting again."
        }
    }
}
