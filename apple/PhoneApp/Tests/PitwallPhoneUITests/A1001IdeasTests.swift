import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A1001 (CONTRACTS-10.md 5.1, 5.2): the pending file, the store of the
// ideas, the values of the Ideas tab, and the fixture host's idea commands.

/// A host for the store: it records each command and answers with what the
/// test gives it. A `nil` answer throws `ConnectionError.stopped`, as a
/// connection that stops does.
@MainActor
final class A1001Host {
    var ready = true
    var commands: [PWCommand.OneOf_Body] = []
    var answer: (PWCommand.OneOf_Body) -> PWCommandResult.OneOf_Result? = { _ in nil }
    /// While set, each command waits until the test calls `release`.
    var holding = false
    var woken = 0
    private var held: [CheckedContinuation<Void, Never>] = []

    var saves: [PWSaveIdea] {
        commands.compactMap { if case .saveIdea(let save) = $0 { return save } else { return nil } }
    }

    func release() {
        holding = false
        for waiter in held { waiter.resume() }
        held = []
    }

    var seam: IdeasHost {
        IdeasHost(
            run: { [self] body in
                commands.append(body)
                if holding { await withCheckedContinuation { held.append($0) } }
                guard let result = answer(body) else { throw ConnectionError.stopped }
                var answered = PWCommandResult()
                answered.result = result
                return answered
            },
            isReady: { [self] in ready }, name: { "Home Mac" }, wake: { [self] in woken += 1 })
    }

    /// Answers `save_idea` with the idea, as a host that stores it.
    static func stores(_ body: PWCommand.OneOf_Body) -> PWCommandResult.OneOf_Result? {
        guard case .saveIdea(let save) = body else { return nil }
        return .idea(a1001_idea(save))
    }
}

func a1001_idea(_ save: PWSaveIdea) -> PWIdea {
    var idea = PWIdea()
    idea.ideaID = save.ideaID
    idea.title = save.title
    idea.body = save.body
    idea.summary = save.summary
    idea.transcript = save.transcript
    idea.source = save.source
    idea.createdMs = save.createdMs
    idea.deviceID = "phone"
    return idea
}

func a1001_sample(_ title: String = "Weekly leagues", id: String = PitwallID.make(), ms: Int64 = 1_795_000_000_000) -> PhoneIdea {
    PhoneIdea(ideaID: id, title: title, body: "Leagues of eight.", summary: "", transcript: "Owner: hi", source: "voice", createdMs: ms)
}

/// Lets the tasks of the main actor run until `condition` holds.
@MainActor func a1001_until(_ what: String, _ condition: @MainActor () -> Bool) async {
    await phoneEventually(what) { condition() }
}

// MARK: The pending file

@MainActor @Test func a1001_saveWritesTheFileFirstThenSendsSaveIdea() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let host = A1001Host()
    host.holding = true
    let store = IdeasStore(file: file, host: host.seam)
    let idea = a1001_sample()
    store.save(idea)

    // On disk before any answer, at the place of the contract.
    #expect(file.url.lastPathComponent == "ideas-pending.json")
    #expect(file.url.deletingLastPathComponent().path == temp.url.path)
    #expect(try file.load() == [idea])
    #expect(store.isPending(idea.ideaID))
    await a1001_until("the save is sent") { host.saves.count == 1 }
    let sent = try #require(host.saves.first)
    #expect(sent.ideaID == idea.ideaID && sent.title == idea.title && sent.body == idea.body)
    #expect(sent.transcript == idea.transcript && sent.source == "voice" && sent.createdMs == idea.createdMs)
    #expect(host.woken == 1, "a save wakes a stopped connection")

    // Only the answer `idea` takes it out of the file.
    host.answer = A1001Host.stores
    host.release()
    await a1001_until("the answer is applied") { !store.isPending(idea.ideaID) }
    #expect(try file.load() == [])
    #expect(!FileManager.default.fileExists(atPath: file.url.path), "an empty file is removed")
    #expect(store.saved.map(\.ideaID) == [idea.ideaID])
    #expect(store.saved.first?.transcript == "", "the list keeps no transcript")
}

@MainActor @Test func a1001_aRefusalOrALostConnectionKeepsTheIdea() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let host = A1001Host()
    var error = PWError()
    error.code = .invalidArgument
    error.message = "This command needs protocol 2."
    host.answer = { _ in .error(error) }
    let store = IdeasStore(file: file, host: host.seam)
    let idea = a1001_sample()
    store.save(idea)
    await a1001_until("the refusal") { store.refused[idea.ideaID] != nil }
    #expect(store.refused[idea.ideaID] == "This command needs protocol 2.")
    #expect(try file.load() == [idea], "an error answer keeps it in the file")

    // Another kind of answer keeps it too.
    host.answer = { _ in .done(PWDone()) }
    store.connected()
    await a1001_until("the second send") { host.saves.count == 2 }
    // A connection that stops before the answer keeps it.
    host.answer = { _ in nil }
    store.connected()
    await a1001_until("the third send") { host.saves.count == 3 }
    await Task.yield()
    #expect(try file.load() == [idea])
    #expect(store.isPending(idea.ideaID))

    // The retry at the next connection has the same ID: the host stores it once.
    host.answer = A1001Host.stores
    store.connected()
    await a1001_until("the answer") { !store.isPending(idea.ideaID) }
    #expect(Set(host.saves.map(\.ideaID)) == [idea.ideaID])
    #expect(store.refused[idea.ideaID] == nil)
    #expect(try file.load() == [])
}

@MainActor @Test func a1001_theFileOutlivesTheAppAndGoesOutAtTheNextConnection() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let first = A1001Host()
    let before = IdeasStore(file: file, host: first.seam)
    let one = a1001_sample("One", ms: 1_000)
    let two = a1001_sample("Two", ms: 2_000)
    before.save(one)
    before.save(two)
    await a1001_until("both tried") { first.saves.count >= 2 }

    // The app starts again: the file is read, and nothing is sent before a connection.
    let host = A1001Host()
    host.answer = A1001Host.stores
    let after = IdeasStore(file: file, host: host.seam)
    #expect(after.pending == [one, two])
    #expect(after.all.map(\.title) == ["Two", "One"], "newest first")
    #expect(host.commands.isEmpty)
    after.connected()
    await a1001_until("both sent and answered") { after.pending.isEmpty }
    #expect(Set(host.saves.map(\.ideaID)) == [one.ideaID, two.ideaID])
    #expect(try file.load() == [])
}

@MainActor @Test func a1001_eachNewSaveSendsTheWholeFileAndASendOnItsWayIsNotRepeated() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let waiting = [a1001_sample("A", ms: 1), a1001_sample("B", ms: 2)]
    try file.write(waiting)
    let host = A1001Host()
    host.holding = true
    let store = IdeasStore(file: file, host: host.seam)
    let third = a1001_sample("C", ms: 3)
    store.save(third)
    await a1001_until("the whole file is sent") { host.saves.count == 3 }
    #expect(Set(host.saves.map(\.title)) == ["A", "B", "C"])

    // While the three wait for their answers, a connection and a save send nothing twice.
    store.connected()
    store.send()
    await Task.yield()
    #expect(host.saves.count == 3)
    host.answer = A1001Host.stores
    host.release()
    await a1001_until("all answered") { store.pending.isEmpty }
    #expect(store.saved.map(\.title) == ["C", "B", "A"])
}

@MainActor @Test func a1001_aFileThatDoesNotParseIsSetAside() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    try Data("{ not json".utf8).write(to: file.url)
    let store = IdeasStore(file: file, host: A1001Host().seam)
    #expect(store.pending.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.url.path))
    let names = try FileManager.default.contentsOfDirectory(atPath: temp.url.path)
    #expect(names.contains { $0.hasPrefix("ideas-pending.json.broken-") }, "kept aside: \(names)")
}

@Test func a1001_theFileKeepsTheFieldsOfSaveIdea() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    let idea = PhoneIdea(
        ideaID: "8a0b2c4d-1e2f-4a3b-8c4d-5e6f7a8b9c0d", title: "T", body: "B", summary: "S", transcript: "Owner: x\nAgent: y", source: "typed",
        createdMs: 42)
    try file.write([idea])
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])
    let stored = try #require((json["ideas"] as? [[String: Any]])?.first)
    #expect(Set(stored.keys) == ["idea_id", "title", "body", "summary", "transcript", "source", "created_ms"])
    #expect(try file.load() == [idea])
    #expect(idea.command.ideaID == idea.ideaID && idea.command.createdMs == 42 && idea.command.transcript == "Owner: x\nAgent: y")
}

// MARK: The store

@MainActor @Test func a1001_theListComesWhenTheHostIsReadyAndKeepsLaterAnswers() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1001Host()
    host.ready = false
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    await store.refresh()
    #expect(host.commands.isEmpty, "no command waits for a connection")
    #expect(IdeasScreen.note(list: store.list, hostReady: false, hostName: "Home Mac") == .notConnected(host: "Home Mac"))

    var listed = PWIdea()
    listed.ideaID = PitwallID.make()
    listed.title = "From the Mac"
    listed.createdMs = 5
    listed.transcript = ""
    host.ready = true
    host.answer = { body in
        if case .listIdeas = body {
            var list = PWIdeaList()
            list.ideas = [listed]
            return .ideas(list)
        }
        return A1001Host.stores(body)
    }
    let mine = a1001_sample("Mine", ms: 9)
    store.save(mine)
    await a1001_until("saved") { store.pending.isEmpty }
    await store.refresh()
    #expect(store.list == .loaded)
    #expect(store.all.map(\.title) == ["Mine", "From the Mac"], "an idea answered after the list was asked stays")
    #expect(IdeasScreen.note(list: store.list, hostReady: true, hostName: "Home Mac") == nil)

    var failure = PWError()
    failure.message = "The database is locked."
    host.answer = { _ in .error(failure) }
    await store.refresh()
    #expect(store.list == .failed("The database is locked."))
}

@MainActor @Test func a1001_readGivesTheTranscript() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1001Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    var full = PWIdea()
    full.ideaID = PitwallID.make()
    full.title = "Leagues"
    full.transcript = "Owner: a\nAgent: b"
    host.answer = { body in
        guard case .readIdea(let read) = body else { return nil }
        if read.ideaID == full.ideaID { return .idea(full) }
        var error = PWError()
        error.code = .notFound
        error.message = "No such idea."
        return .error(error)
    }
    let read = try await store.read(full.ideaID)
    #expect(read.transcript == "Owner: a\nAgent: b")
    await #expect(throws: IdeasError.refused("No such idea.")) { try await store.read(PitwallID.make()) }

    // One that waits is read from the file, with no command.
    host.answer = { _ in nil }
    let waiting = a1001_sample()
    store.save(waiting)
    let count = host.commands.count
    #expect(try await store.read(waiting.ideaID) == waiting)
    #expect(host.commands.count == count)

    host.ready = false
    await #expect(throws: IdeasError.notConnected(host: "Home Mac")) { try await store.read(full.ideaID) }
}

// MARK: Values of the screens

@Test func a1001_aTypedIdeaTakesItsFirstLineAsTitle() throws {
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    let idea = try #require(PhoneIdea.typed("  Share sheet into Ideas \nA link and one line.\n", id: "x", now: now))
    #expect(idea.title == "Share sheet into Ideas")
    #expect(idea.body == "A link and one line.")
    #expect(idea.source == "typed" && idea.summary.isEmpty && idea.transcript.isEmpty)
    #expect(idea.createdMs == 1_795_000_000_000)
    #expect(PhoneIdea.typed(" \n ", id: "x", now: now) == nil)
    #expect(PhoneIdea.typed("One line", id: "x", now: now)?.body == "")
}

@Test func a1001_theRowsOfTheList() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 16, minute: 40)) ?? Date()
    func at(_ minutes: Int, _ title: String, summary: String = "", body: String = "") -> PhoneIdea {
        PhoneIdea(
            ideaID: title, title: title, body: body, summary: summary, transcript: "", source: "voice",
            createdMs: PhoneIdea.milliseconds(now.addingTimeInterval(-Double(minutes * 60))))
    }
    let ideas = [
        at(30 * 24 * 60, "old"), at(4, "new", summary: "\n  First line\nsecond"), at(20 * 60, "yesterday", body: "Body line"),
        at(3 * 24 * 60, "week"),
    ]
    let sections = IdeasScreen.sections(ideas, pending: ["new"], now: now, calendar: calendar)
    #expect(sections.map(\.title) == ["Today", "Yesterday", "Previous 7 days", "Earlier"])
    #expect(sections.flatMap(\.rows).map(\.id) == ["new", "yesterday", "week", "old"])
    let first = sections[0].rows[0]
    #expect(first.line == "First line" && first.age == "4m" && first.pending)
    #expect(sections[1].rows[0].line == "Body line" && !sections[1].rows[0].pending)

    var values = PhoneIdeasSample.values()
    #expect(values.summary == "11 ideas · 1 not sent yet")
    values.sections = []
    #expect(values.summary == "No ideas yet")
    #expect(IdeasScreen.turn("Owner: hi") == ("You", "hi", true))
    #expect(IdeasScreen.turn("Agent: yes") == ("Bastion", "yes", false))
    #expect(IdeaScreen.point("- a point") == "a point")
}

@MainActor @Test func a1001_theIdeasScreensDrawAndScreenOpensThem() throws {
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "ideas"]) == .ideas)
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "ideas-talking"]) == .ideasTalking)
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "idea"]) == .idea)
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "chat"]) == nil)
    #expect(PhoneRoot.path(for: ["--screen", "ideas"]) == [])
    #if os(macOS)
    for screen in [PhoneScreen.ideas, .ideasEmpty, .ideasTalking, .idea] {
        let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: screen)))
        expectThemePicture(bitmap, screen.rawValue, colors: 40)
    }
    #endif
}

// MARK: The fixture host

@MainActor @Test func a1001_theFixtureHostKeepsIdeasOverTheRealPath() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    let (store, talk) = PhoneRoot.ideasParts(model: model, folder: temp.folder)

    // Saved before any connection: it waits in the file.
    let typed = try #require(PhoneIdea.typed("Leagues for gyms of ten", id: PitwallID.make(), now: Date()))
    store.save(typed)
    #expect(store.isPending(typed.ideaID))
    model.start()
    // The connection becomes ready: the file goes out and the list comes.
    await phoneEventually("the idea is answered and the list is loaded") { store.pending.isEmpty && store.list == .loaded }
    let titles = store.all.map(\.title)
    #expect(titles.first == "Leagues for gyms of ten")
    #expect(titles.contains("Weekly leagues in FitFight"))
    #expect(!titles.contains("Morning brief read out at 8"), "the idea that waits in the pictures is not on the host")
    let leagues = try await store.read(PhoneIdeasSample.leaguesID)
    #expect(leagues.transcript == PhoneIdeasSample.leaguesTranscript.joined(separator: "\n"))

    // A talk asks start_voice: the fixture has no voice key.
    let started = VoiceTalk(
        store: store, hosts: { model.hosts }, facts: { model.chatFacts }, permission: { true },
        makeLine: { _, _, _ in A1001Line() }, makeSound: { A1001Sound() })
    started.start()
    await phoneEventually("the talk ends") { started.end != nil }
    #expect(started.end == .failed("Voice is off on this host. Run: pitwall voice key"))
    #expect(talk.phase == .idle)
    await model.stop()
}

// MARK: The limits (CONTRACTS-10.md 1)

@Test func a1001_anIdeaIsCutToTheLimitsAtACharacter() {
    // Two bytes for "é", four for "🎾", 18 for the family: none is split.
    let family = "👨‍👩‍👧"
    let title = "  " + String(repeating: "é", count: 140) + "🎾" + family + String(repeating: "x", count: 50) + "  "
    let body = String(repeating: "🎾", count: 5_000)
    let summary = String(repeating: "a", count: Limits.ideaTextMaxBytes)
    var turns: [String] = []
    var number = 0
    while turns.joined(separator: "\n").utf8.count <= Limits.ideaTranscriptMaxBytes + 1_000 {
        number += 1
        turns.append(number % 2 == 0 ? "Agent: turn \(number) — ça marche." : "Owner: turn \(number), with \(family).")
    }
    let transcript = turns.joined(separator: "\n")
    let idea = PhoneIdea(ideaID: "i", title: title, body: body, summary: summary, transcript: transcript, source: "voice", createdMs: 1)
    let cut = idea.cutToLimits

    #expect(cut.title.utf8.count <= Limits.ideaTitleMaxBytes)
    #expect(cut.title == String(repeating: "é", count: 140) + "🎾", "the family of 18 bytes would pass the limit: it is left out whole")
    #expect(cut.body.utf8.count <= Limits.ideaTextMaxBytes && cut.body.utf8.count > Limits.ideaTextMaxBytes - 4)
    #expect(body.hasPrefix(cut.body) && cut.body.allSatisfy { $0 == "🎾" })
    #expect(cut.summary == summary, "a text at the limit is kept whole")
    #expect(cut.transcript.utf8.count <= Limits.ideaTranscriptMaxBytes)
    #expect(transcript.hasSuffix(cut.transcript), "the end of the talk stays")
    #expect(cut.transcript.hasPrefix("Owner: ") || cut.transcript.hasPrefix("Agent: "), "from a whole turn")
    #expect(cut.transcript.hasSuffix(turns.last ?? "-"))
    #expect(cut.ideaID == "i" && cut.source == "voice" && cut.createdMs == 1)
    // Under the limits nothing changes but the trim of the title.
    let small = PhoneIdea(ideaID: "s", title: " Leagues ", body: "B", summary: "S", transcript: "Owner: a", source: "typed", createdMs: 2)
    #expect(small.cutToLimits == PhoneIdea(ideaID: "s", title: "Leagues", body: "B", summary: "S", transcript: "Owner: a", source: "typed", createdMs: 2))
    // One character larger than the limit alone: cut between its scalars, never empty.
    let marks = "e" + String(repeating: "\u{301}", count: 200)
    #expect(PhoneIdea.start(of: marks, maxBytes: Limits.ideaTitleMaxBytes).utf8.count <= Limits.ideaTitleMaxBytes)
    #expect(!PhoneIdea.start(of: marks, maxBytes: Limits.ideaTitleMaxBytes).isEmpty)
    // One line longer than the limit keeps its end.
    #expect(PhoneIdea.end(of: "Owner: " + String(repeating: "z", count: 20), maxBytes: 10) == String(repeating: "z", count: 10))
}

@MainActor @Test func a1001_theCutIdeaIsWhatGoesIntoTheFileAndToTheHost() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    // A file of an older build, with an idea over the limit, is cut when it is read.
    let old = a1001_sample(String(repeating: "o", count: Limits.ideaTitleMaxBytes + 50), ms: 1)
    try file.write([old])
    let host = A1001Host()
    host.holding = true
    let store = IdeasStore(file: file, host: host.seam)
    #expect(store.pending.first?.title.utf8.count == Limits.ideaTitleMaxBytes)

    var big = a1001_sample("Leagues", ms: 2)
    big.body = String(repeating: "b", count: Limits.ideaTextMaxBytes + 10)
    big.transcript = "Owner: start\n" + String(repeating: "t", count: Limits.ideaTranscriptMaxBytes) + "\nAgent: Saved."
    store.save(big)
    let stored = try #require(try file.load().first { $0.ideaID == big.ideaID })
    #expect(stored == big.cutToLimits)
    #expect(stored.body.utf8.count == Limits.ideaTextMaxBytes)
    #expect(stored.transcript == "Agent: Saved.", "the newest whole turn that fits")
    await a1001_until("both sent") { host.saves.count == 2 }
    let sent = try #require(host.saves.first { $0.ideaID == big.ideaID })
    #expect(sent.body.utf8.count == Limits.ideaTextMaxBytes && sent.transcript == stored.transcript)
    #expect(host.saves.allSatisfy { $0.title.utf8.count <= Limits.ideaTitleMaxBytes })
    host.release()
}
