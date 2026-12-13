import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3233Source(_ store: IdeasStore, paired: Bool = true, live: Bool = true) -> PhoneDrawerSearchIdea {
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = paired ? "paired" : nil
    return PhoneDrawerSearchIdea(
        store: store, owner: PhoneDrawerGroups(host, machine: "Home", connection: nil),
        version: store.x.hostVersion, live: { _ in live }, confirm: { _ in })
}

@MainActor @Test func a3233_thresholdUsesTrimmedCharactersAndKeepsTheOriginalText() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let host = A1001Host()
    host.holding = true
    let store = IdeasStore(file: file, host: host.seam)
    let source = a3233Source(store)
    for term in ["", "    ", "  abc\n", " 🇫🇷👩🏽‍💻a\u{301} "] {
        #expect(!PhoneDrawerSearchIdea.offered(term))
        #expect(throws: IdeasError.self) { try source.save(term, query: term, previous: nil) }
    }
    #expect(PhoneDrawerSearchIdea.offered("  🇫🇷👩🏽‍💻a\u{301}雪 "))
    let tooLong = String(repeating: "☀", count: Limits.ideaTitleMaxBytes)
    #expect(throws: IdeasError.self) { try source.save(tooLong, query: tooLong, previous: nil) }
    #expect(store.pending.isEmpty && host.commands.isEmpty)
    let term = "Paris 👩🏽‍💻 🇫🇷\nNeige et soleil"
    let ticket = try source.save(term, query: " \n\(term)  ", previous: nil)
    #expect(ticket.idea.title == "Paris 👩🏽‍💻 🇫🇷" && ticket.idea.body == "Neige et soleil")
    #expect(ticket.idea.source == PhoneIdea.Source.typed && ticket.idea.editedMs == 0)
    #expect(try file.load() == [ticket.idea])
    #expect(source.state(ticket) == .queued)
    #expect(throws: IdeasError.self) { try source.save(term, query: term, previous: ticket) }
    let repeated = try source.save(term, query: term, previous: nil)
    #expect(repeated == ticket)
    await a1001_until("one save") { host.saves.count == 1 }
    #expect(host.woken == 1)
    host.answer = A1001Host.stores
    host.release()
    await a1001_until("stored on the Mac") { source.state(ticket) == .saved }
    #expect(try file.load().isEmpty)
    #expect(store.saved == [ticket.idea] && host.saves.count == 1)
}

@MainActor @Test func a3233_changedTextHostOrConnectionCannotStartASave() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1001Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let term = "New plan"
    let first = a3233Source(store)
    #expect(first.state(nil) == .ready)
    #expect(throws: IdeasError.self) { try first.save(term, query: "New plans", previous: nil) }
    for source in [a3233Source(store, paired: false), a3233Source(store, live: false)] {
        #expect(throws: IdeasError.self) { try source.save(term, query: term, previous: nil) }
    }
    host.ready = false
    #expect(throws: IdeasError.self) { try first.save(term, query: term, previous: nil) }
    host.ready = true
    store.x.selectHost("new owner")
    #expect(throws: IdeasError.self) { try first.save(term, query: term, previous: nil) }
    #expect(host.woken == 0 && host.commands.isEmpty && store.pending.isEmpty)
}

@MainActor @Test func a3233_refusalRetainsOnePendingIdeaUntilTheStandardRetry() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1001Host()
    host.answer = { _ in
        var error = BNError()
        error.message = "Cannot save on this Mac"
        return .error(error)
    }
    let file = PendingIdeasFile(folder: temp.folder)
    let store = IdeasStore(file: file, host: host.seam)
    let source = a3233Source(store)
    let term = "Hiking notes"
    let ticket = try source.save(term, query: term, previous: nil)
    await a1001_until("refusal returned") { !store.refused.isEmpty }
    #expect(source.state(ticket) == .failed("Queued on this iPhone. Cannot save on this Mac"))
    #expect(try file.load() == [ticket.idea])
    host.answer = A1001Host.stores
    store.send()
    await a1001_until("save confirmed") { source.state(ticket) == .saved }
    #expect(host.saves.map(\.ideaID) == [ticket.idea.ideaID, ticket.idea.ideaID])
    store.x.selectHost("new owner")
    #expect(source.state(ticket) != .saved)
}

@MainActor @Test func a3233_aWriteFailureNeverClaimsDurableStorage() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let blocker = temp.url.appendingPathComponent("file")
    try Data().write(to: blocker)
    let host = A1001Host()
    host.holding = true
    let store = IdeasStore(file: PendingIdeasFile(url: blocker.appendingPathComponent("pending")), host: host.seam)
    let source = a3233Source(store)
    let term = "Travel plans"
    let ticket = try source.save(term, query: term, previous: nil)
    await a1001_until("ordinary host save submitted") { host.saves.count == 1 }
    defer { host.release() }
    guard case .failed(let reason) = source.state(ticket) else {
        Issue.record("In-memory idea was presented as saved")
        return
    }
    #expect(reason.contains("Only in memory"))
    #expect(store.pending == [ticket.idea] && store.saved.isEmpty)
}
