import Foundation
import Observation

/// The host owns the schedule. Keep the report only while this exact selection is visible.
@MainActor @Observable
public final class HabitBook {
    public typealias Target = OwnerMemoryBook.Target

    public private(set) var snapshot: BNHabitBook?
    public private(set) var loading = false
    public private(set) var saving = false
    public private(set) var message: String?
    private(set) var notice: String?

    func dismissNotice() { notice = nil }

    private(set) var activity: BNHabitActivity?
    private(set) var readingActivity = false
    private(set) var activityMessage: String?
    private(set) var activityVisit = UUID()
    private var reader: Task<Void, Never>?

    private var target: Target?
    private var generation: Int?
    private var operation: Task<Bool, Never>?
    private var visit = UUID()

    public init() {}

    func hideActivity() {
        activityVisit = UUID()
        reader?.cancel()
        reader = nil
        activity = nil
        activityMessage = nil
        readingActivity = false
    }

    func readActivity(
        revision: String, on target: Target, current: @escaping @MainActor () -> Target?
    ) async {
        guard !Task.isCancelled, self.target == target, reader == nil, operation == nil,
              let snapshot, snapshot.revision == revision, let generation else { return }
        guard current() == target else { close(); return }
        hideActivity()
        let token = activityVisit
        readingActivity = true
        let task = Task { @MainActor in
            defer {
                if self.activityVisit == token {
                    self.reader = nil
                    self.readingActivity = false
                }
            }
            do {
                guard self.activityVisit == token, current() == target else { throw CancellationError() }
                let chart = try await target.connection.habitActivity(
                    revision, generation: generation, expectedHostID: target.expectedHostID
                )
                guard await target.connection.chatActionGeneration == generation,
                      self.activityVisit == token, current() == target else { throw ConnectionError.stopped }
                try Task.checkCancellation()
                guard chart.checkedMs >= snapshot.checkedMs else { throw CommandError(code: .failedPrecondition, message: "Refresh Habits to check the clock.") }
                self.activity = chart
            } catch {
                let ready = await target.connection.chatActionGeneration
                guard self.activityVisit == token else { return }
                if current() != target || ready != generation {
                    self.close()
                } else if !Task.isCancelled {
                    self.activityMessage = "Couldn’t verify activity. Refresh Habits and try again."
                }
            }
        }
        reader = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    public func close() {
        hideActivity()
        visit = UUID()
        operation?.cancel()
        operation = nil
        target = nil
        generation = nil
        snapshot = nil
        loading = false
        saving = false
        notice = nil
        message = nil
    }

    public func load(_ target: Target, current: @escaping @MainActor () -> Target?) async {
        guard !Task.isCancelled else { return }
        guard !target.recordID.isEmpty, current() == target else {
            if self.target == target { close() }
            return
        }
        guard self.target != target || operation == nil else { return }
        close()
        self.target = target
        loading = true
        _ = await perform(nil, on: target, current: current)
    }

    public func change(
        _ action: BNChangeHabit.OneOf_Action, revision: String, on target: Target,
        current: @escaping @MainActor () -> Target?
    ) async -> Bool {
        guard !Task.isCancelled, self.target == target, operation == nil, let snapshot else { return false }
        guard current() == target else { close(); return false }
        notice = nil
        guard revision.utf8.elementsEqual(snapshot.revision.utf8),
              let request = Self.request(action, in: snapshot) else {
            message = "Check your habit and refresh the list before trying again."
            return false
        }
        hideActivity()
        saving = true
        message = nil
        return await perform(request, on: target, current: current)
    }

    private static func confirmation(_ change: BNChangeHabit, in snapshot: BNHabitBook) -> String? {
        func name(_ id: String) -> String? {
            snapshot.habits.first { $0.task.habitID == id }?.task.name
        }
        switch change.action {
        case .pause(let id): return name(id).map { "Paused “\($0)”. Resume it to run on schedule." }
        case .resume(let id): return name(id).map { "“\($0)” is on again." }
        case .skip(let slot): return name(slot.habitID).map { "Skipped one run of “\($0)”." }
        case .restore(let slot): return name(slot.habitID).map { "Restored one run of “\($0)”." }
        default: return nil
        }
    }

    private func perform(_ change: BNChangeHabit?, on target: Target, current: @escaping @MainActor () -> Target?) async -> Bool {
        let visit = self.visit
        let previous = snapshot
        let connection = target.connection
        @MainActor func checkSelection() throws {
            guard !Task.isCancelled, self.visit == visit, current() == target else { throw CancellationError() }
        }
        let task = Task { @MainActor in
            defer {
                if self.visit == visit {
                    self.loading = false
                    self.saving = false
                    self.operation = nil
                }
            }
            do {
                guard let ready = await connection.chatActionGeneration,
                      change == nil || self.generation == ready else { throw ConnectionError.stopped }
                try checkSelection()
                if let change {
                    try await connection.changeHabit(change, generation: ready, expectedHostID: target.expectedHostID)
                    try checkSelection()
                }
                let fresh = try await connection.habits(generation: ready, expectedHostID: target.expectedHostID)
                try checkSelection()
                guard await connection.chatActionGeneration == ready else { throw ConnectionError.stopped }
                try checkSelection()
                self.snapshot = fresh
                self.generation = ready
                if let change, let previous {
                    guard try Self.confirmed(change, from: previous, to: fresh) else {
                        self.message = "Habits changed again. Review the latest reports."
                        return false
                    }
                    self.notice = Self.confirmation(change, in: fresh)
                }
                return true
            } catch {
                guard self.visit == visit else { return false }
                let cancelled = Task.isCancelled || current() != target
                self.close()
                if !cancelled {
                    self.message = change == nil
                        ? "Couldn’t verify Habits on this Mac. Reconnect and refresh."
                        : "Couldn’t confirm the change. Refresh Habits before trying again."
                }
                return false
            }
        }
        operation = task
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}
