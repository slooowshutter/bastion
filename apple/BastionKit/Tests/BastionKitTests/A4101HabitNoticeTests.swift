import Testing
@testable import BastionKit

@Test @MainActor func a4101_noticesRequireTheSavedScheduleAndEndOnRefresh() async throws {
    try await withHabitActivity96 { book, target, wire, source, _ in
        let first = try #require(source.habits.first)
        let id = first.task.habitID
        let slot = BNHabitSlot.with { $0.habitID = id; $0.atMs = first.nextMs }
        let actions: [(BNChangeHabit.OneOf_Action, String)] = [
            (.pause(id), "Paused"), (.resume(id), "on again"), (.skip(slot), "Skipped"), (.restore(slot), "Restored")
        ]
        for (action, text) in actions {
            let revision = try #require(book.snapshot?.revision)
            let accepted = await book.change(action, revision: revision, on: target) { target }
            try #require(accepted)
            let notice = try #require(book.notice)
            #expect(notice.contains(first.task.name) && notice.contains(text))
            #expect(book.message == nil)
        }
        book.dismissNotice()
        #expect(book.notice == nil)
        let revision = try #require(book.snapshot?.revision)
        let changed = await book.change(.pause(id), revision: revision, on: target) { target }
        #expect(changed && book.notice != nil)
        await book.load(target) { target }
        #expect(book.notice == nil)
        await wire.refuseToChange()
        let current = try #require(book.snapshot?.revision)
        let uncertain = await book.change(.resume(id), revision: current, on: target) { target }
        #expect(!uncertain && book.message != nil && book.notice == nil)
        let stale = await book.change(.resume(id), revision: source.revision, on: target) { target }
        #expect(!stale && book.notice == nil)
        book.close()
        #expect(book.message == nil && book.notice == nil)
    }
}
