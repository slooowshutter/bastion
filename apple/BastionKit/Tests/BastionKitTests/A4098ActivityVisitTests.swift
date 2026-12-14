import SwiftUI
import Testing
@testable import BastionKit

@Test @MainActor func a4098_marksAreValidOnlyOnTheirChartAndSameProjectVisit() async throws {
    try await withHabitActivity96 { book, target, wire, source, chart in
        let visit = HabitBoardActivityVisit(target: target, snapshot: source)
        let id = try #require(source.habits.first?.task.habitID)
        let read = Task { await book.readActivity(revision: source.revision, on: target) { target } }
        try await wire.waitForRead()
        try await wire.reply(.habitActivity(chart))
        await read.value
        let token = book.activityVisit
        #expect(visit.accepts(id, visit: visit.id, current: target, book: book, chart: token))
        #expect(!visit.accepts(BastionID.make(), visit: visit.id, current: target, book: book, chart: token))
        #expect(!visit.accepts(id, visit: nil, current: target, book: book, chart: token))
        let replacement = HabitBook.Target(
            recordID: target.recordID, connection: target.connection, expectedHostID: wire.identity, epoch: target.epoch + 1
        )
        #expect(!visit.accepts(id, visit: visit.id, current: replacement, book: book, chart: token))
        let view = HabitBoardActivity(book: book, visit: visit, projects: [], close: {}, choose: { _, _ in
            Issue.record("Rendering the chart selected a report")
        })
        let rendered = try #require(ImageRenderer(content: view).cgImage)
        #expect(rendered.width > 0 && rendered.height > 0)
        book.hideActivity()
        #expect(!visit.accepts(id, visit: visit.id, current: target, book: book, chart: token))
        let again = Task { await book.readActivity(revision: source.revision, on: target) { target } }
        try await wire.waitForRead()
        try await wire.reply(.habitActivity(chart))
        await again.value
        #expect(book.activity == chart)
        #expect(!visit.accepts(id, visit: visit.id, current: target, book: book, chart: token))
    }
}
