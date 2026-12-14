import Foundation

extension HabitBook {
    private nonisolated static func timestamp(_ ms: UInt64) -> Bool {
        ms > 0 && ms <= UInt64(Int64.max)
    }

    private nonisolated static func slot(_ ms: UInt64) -> Bool {
        timestamp(ms) && ms >= Limits.habitEpochMs && (ms - Limits.habitEpochMs).isMultiple(of: Limits.habitWeekMs)
    }

    private nonisolated static func upcoming(_ ms: UInt64, in row: BNHabit) -> Bool {
        row.nextMs > 0 && slot(ms) && ms >= row.nextMs
            && (ms - row.nextMs) / Limits.habitWeekMs < UInt64(Limits.habitUpcoming)
    }

    private nonisolated static func clean(_ text: String) -> Bool {
        !text.unicodeScalars.contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control }
    }

    private nonisolated static func valid(_ task: BNHabitDraft) -> Bool {
        guard task.unknownFields.data.isEmpty, BastionID.isValid(task.habitID), BastionID.isValid(task.projectID),
              timestamp(task.projectCreatedMs), task.note.utf8.count <= Limits.ideaTextMaxBytes,
              !task.name.isEmpty, !task.projectName.isEmpty, task.name.unicodeScalars.count <= Limits.nameMaxChars,
              task.projectName.unicodeScalars.count <= Limits.nameMaxChars else { return false }
        return [task.name, task.projectName, task.note].allSatisfy {
            clean($0) && $0.unicodeScalars.first?.properties.isWhitespace != true
                && $0.unicodeScalars.last?.properties.isWhitespace != true
        }
    }

    private nonisolated static func valid(_ run: BNHabitRun) -> Bool {
        guard run.unknownFields.data.isEmpty, timestamp(run.ranMs), run.toMs >= Limits.habitWeekMs,
              run.fromMs == run.toMs - Limits.habitWeekMs, run.toMs <= run.ranMs,
              run.manual ? run.toMs == run.ranMs : slot(run.toMs),
              run.workspaces <= UInt64(Int64.max), run.calls <= UInt64(Int64.max), run.turns <= UInt64(Int64.max),
              run.failedCalls <= run.calls, run.failedTurns <= run.turns, run.chats <= run.turns,
              run.turns == 0 || run.chats > 0 else { return false }
        return run.workspaces > 0 || (run.turns == 0 && run.calls == 0)
    }

    nonisolated static func valid(_ book: BNHabitBook) throws -> Bool {
        guard book.unknownFields.data.isEmpty, timestamp(book.checkedMs),
              BastionID.isValid(book.revision) || (book.revision.isEmpty && book.habits.isEmpty),
              book.habits.count <= Limits.habitMax else { return false }
        var ids = Set<String>()
        for row in book.habits {
            guard row.unknownFields.data.isEmpty, row.hasTask, valid(row.task), ids.insert(row.task.habitID).inserted,
                  timestamp(row.createdMs), row.nextMs == 0 || (slot(row.nextMs) && row.nextMs > row.createdMs),
                  row.lastSlotMs == 0 || (slot(row.lastSlotMs) && row.lastSlotMs > row.createdMs),
                  row.nextMs == 0 || row.nextMs > row.lastSlotMs,
                  row.skippedMs.count <= Limits.habitUpcoming, row.history.count <= Limits.habitHistory,
                  row.skippedMs.allSatisfy({ upcoming($0, in: row) }),
                  zip(row.skippedMs, row.skippedMs.dropFirst()).allSatisfy({ $0.0 < $0.1 }) else { return false }
            // Clock rollback can reorder execution times. Scheduled slots still advance only once.
            var later = row.nextMs
            for run in row.history {
                guard valid(run) else { return false }
                if !run.manual {
                    guard run.toMs > row.createdMs, run.toMs <= row.lastSlotMs, later == 0 || run.toMs < later else { return false }
                    later = run.toMs
                }
            }
        }
        return try book.serializedData().count <= Limits.ideaListBytes
    }

    nonisolated static func valid(_ change: BNChangeHabit) -> Bool {
        guard change.unknownFields.data.isEmpty else { return false }
        if case .create(let task) = change.action {
            return (change.expectedRevision.isEmpty || BastionID.isValid(change.expectedRevision)) && valid(task)
        }
        guard BastionID.isValid(change.expectedRevision) else { return false }
        switch change.action {
        case .pause(let id), .resume(let id), .remove(let id), .runNow(let id): return BastionID.isValid(id)
        case .skip(let value), .restore(let value):
            return value.unknownFields.data.isEmpty && BastionID.isValid(value.habitID) && slot(value.atMs)
        default: return false
        }
    }

    static func request(_ action: BNChangeHabit.OneOf_Action, in book: BNHabitBook) -> BNChangeHabit? {
        var request = BNChangeHabit()
        request.expectedRevision = book.revision
        request.action = action
        func row(_ id: String) -> BNHabit? { book.habits.first { $0.task.habitID == id } }
        switch action {
        case .create(var task):
            guard book.habits.count < Limits.habitMax, row(task.habitID) == nil,
                  task.note.utf8.count <= Limits.ideaTextMaxBytes, clean(task.name), clean(task.note) else { return nil }
            task.name = task.name.trimmingCharacters(in: .whitespacesAndNewlines)
            task.note = task.note.trimmingCharacters(in: .whitespacesAndNewlines)
            request.action = .create(task)
        case .pause(let id):
            guard let habit = row(id), habit.nextMs != 0 else { return nil }
        case .resume(let id):
            guard row(id)?.nextMs == 0 else { return nil }
        case .runNow(let id), .remove(let id):
            guard row(id) != nil else { return nil }
        case .skip(let value), .restore(let value):
            let restoring = if case .restore = action { true } else { false }
            guard let habit = row(value.habitID), value.atMs > book.checkedMs, upcoming(value.atMs, in: habit),
                  habit.skippedMs.contains(value.atMs) == restoring else { return nil }
        }
        return valid(request) ? request : nil
    }

    /// Done acknowledges the write. Only a fresh book with exactly the requested change confirms it.
    static func confirmed(_ change: BNChangeHabit, from old: BNHabitBook, to fresh: BNHabitBook) throws -> Bool {
        guard !fresh.revision.isEmpty, fresh.revision != old.revision else { return false }
        var expected = old
        expected.revision = fresh.revision
        expected.checkedMs = fresh.checkedMs
        func index(_ id: String) -> Int? { old.habits.firstIndex { $0.task.habitID == id } }
        switch change.action {
        case .create(let task):
            guard var added = fresh.habits.first, added.nextMs > added.createdMs,
                  added.nextMs - added.createdMs <= Limits.habitWeekMs else { return false }
            added.task = task
            added.lastSlotMs = 0
            added.history = []
            added.skippedMs = []
            expected.habits.insert(added, at: 0)
        case .remove(let id):
            guard let i = index(id) else { return false }
            expected.habits.remove(at: i)
        case .pause(let id):
            guard let i = index(id) else { return false }
            expected.habits[i].nextMs = 0
            expected.habits[i].skippedMs = []
        case .resume(let id):
            guard let i = index(id), fresh.habits.indices.contains(i), fresh.habits[i].nextMs > 0 else { return false }
            expected.habits[i].nextMs = fresh.habits[i].nextMs
        case .runNow(let id):
            guard let i = index(id), fresh.habits.indices.contains(i),
                  let run = fresh.habits[i].history.first, run.manual else { return false }
            let kept = old.habits[i].history.prefix(Limits.habitHistory - 1)
            expected.habits[i].history = [run] + Array(kept)
        case .skip(let value):
            guard let i = index(value.habitID) else { return false }
            expected.habits[i].skippedMs.append(value.atMs)
            expected.habits[i].skippedMs.sort()
        case .restore(let value):
            guard let i = index(value.habitID) else { return false }
            expected.habits[i].skippedMs.removeAll { $0 == value.atMs }
        case nil: return false
        }
        // Swift String equality would also accept canonically equivalent replacement text.
        return try expected.serializedData() == fresh.serializedData()
    }
}
