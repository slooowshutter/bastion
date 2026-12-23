import Foundation
import Observation
import os

/// A confirmation belongs to one explicit check in this Usage visit, even
/// when a later check of the same organization returns the same revision.
@MainActor @Observable
public final class ResetWindowEditor {
    public typealias Target = UsageChange<ResetDefault>.Target

    public enum Window: String, Sendable, CaseIterable {
        case fiveHours = "5h"
        case day = "24h"
        case any

        public var label: String {
            self == .any ? "Any" : "\(rawValue.dropLast()) hours"
        }
    }

    public struct Reading: Equatable, Sendable {
        public let window: Window
        public let revision: String
        private let check = UUID()
        let request: BNReadResetWindow
        let hostID: String
        let generation: Int

        init?(_ value: BNResetWindow, request: BNReadResetWindow, hostID: String, generation: Int) {
            guard value.unknownFields.data.isEmpty, value.hasTarget,
                  value.target.unknownFields.data.isEmpty,
                  value.target == request, value.target.organizationName.utf8.elementsEqual(request.organizationName.utf8),
                  let window = Window(rawValue: value.window),
                  value.revision.isEmpty ? window == .any : BastionID.isValid(value.revision) else { return nil }
            self.request = request
            self.hostID = hostID
            self.generation = generation
            self.window = window
            revision = value.revision
        }
    }

    private var target: Target?
    private var checked: Reading?
    private var attempt: UUID?
    private var notice: String?

    public init() {}

    public var busy: Bool { attempt != nil }

    public func reading(for target: Target) -> Reading? {
        self.target == target ? checked : nil
    }

    public func message(for target: Target) -> String? {
        self.target == target ? notice : nil
    }

    public func clear() {
        attempt = nil
        target = nil
        checked = nil
        notice = nil
    }

    public func check(_ target: Target, current: @escaping @MainActor () -> Target?) async {
        await update(target, choosing: nil, current: current)
    }

    public func select(_ window: Window, from reading: Reading, for target: Target,
                       current: @escaping @MainActor () -> Target?) async {
        guard self.reading(for: target) == reading, window != reading.window else { return }
        await update(target, choosing: window, current: current)
    }

    private func update(_ choice: Target, choosing window: Window?, current: @MainActor () -> Target?) async {
        guard !busy, !Task.isCancelled else { return }
        guard current() == choice else {
            if target == choice { clear() }
            return
        }
        if window == nil { clear() }
        guard choice.policy.automatic, !choice.machine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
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
            if let window {
                guard let checked, checked.generation == live else { throw ConnectionError.stopped }
                try await choice.connection.setResetWindow(window, replacing: checked)
                guard active() else { return }
            }
            let reply = try await choice.connection.readResetWindow(
                for: choice.policy, generation: live, expectedHostID: choice.hostID)
            guard active() else { return }
            guard await choice.connection.chatActionGeneration == live else { throw ConnectionError.stopped }
            guard active() else { return }
            if let window {
                guard reply.window == window, !reply.revision.isEmpty, reply.revision != checked?.revision else {
                    throw CommandError(code: .failedPrecondition, message: "The Mac did not confirm the longest wait.")
                }
                notice = "Longest wait for \(choice.policy.owner.name) on \(choice.machine) is now \(window.label)."
            }
            checked = reply
        } catch {
            Logger(subsystem: "com.marclamy.bastion", category: "account-switching")
                .error("Longest wait could not be confirmed: \(String(describing: error), privacy: .private)")
            guard active() else { return }
            checked = nil
            notice = "Couldn’t confirm the longest wait. Check the connection and the setting again."
        }
    }
}
