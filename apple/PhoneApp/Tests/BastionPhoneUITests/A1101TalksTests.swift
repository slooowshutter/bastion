import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A1101 (CONTRACTS-11.md 7.6 and 7.7): the merge of lines and ideas by
// time, the rows of the Talks list, a talk with two parts, the link of an
// idea to its talk, the fixture host's talks, settings and voices, and the
// pictures of the new screens.

private func a1101_line(_ seq: UInt32, _ at: Int64, part: UInt32 = 1, _ who: String = "owner") -> PhoneTalkLine {
    PhoneTalkLine(seq: seq, who: who, text: "line \(seq)", atMs: at, part: part)
}

private func a1101_idea(_ id: String, _ at: Int64) -> PhoneIdea {
    PhoneIdea(ideaID: id, title: id, body: "", summary: "", transcript: "", source: "voice", createdMs: at, talkID: "t")
}

private func a1101_words(_ blocks: [TalkPartBlock]) -> [[String]] {
    blocks.map { block in
        block.items.map {
            switch $0 {
            case .line(let line): "l\(line.seq)"
            case .idea(let idea): idea.ideaID
            }
        }
    }
}

@Test func a1101_theLinesAndTheIdeasOfATalkMergeByTime() {
    let parts = [
        PhoneTalkPart(part: 2, startedMs: 1_000, endedMs: 1_500, endReason: .agent, summary: "Two."),
        PhoneTalkPart(part: 1, startedMs: 100, endedMs: 400, endReason: .stopped, summary: "One."),
    ]
    let lines = [
        a1101_line(3, 300), a1101_line(1, 110), a1101_line(2, 200, "agent"),
        a1101_line(4, 1_100, part: 2), a1101_line(5, 1_200, part: 2, "agent"),
    ]
    let ideas = [
        // Before every line of its part; between two lines; at the time of a line (after it);
        // after the last line of part 1 but before part 2; in part 2 after its last line.
        a1101_idea("early", 50), a1101_idea("between", 250), a1101_idea("tie", 200), a1101_idea("gap", 600), a1101_idea("late", 1_400),
    ]
    let talk = PhoneTalk(
        talkID: "t", startedMs: 100, title: "T", firstLine: "", ideaCount: 5, lengthMs: 800, parts: parts, lines: lines, ideas: ideas)
    let blocks = talk.timeline
    #expect(blocks.map(\.part.part) == [1, 2], "the parts in order")
    #expect(a1101_words(blocks) == [["early", "l1", "l2", "tie", "between", "l3", "gap"], ["l4", "l5", "late"]])

    // A talk with no idea is its lines; one with no part shows nothing.
    let plain = PhoneTalk(talkID: "p", startedMs: 0, title: "", firstLine: "", ideaCount: 0, lengthMs: 0, parts: [parts[1]], lines: Array(lines.prefix(3)))
    #expect(a1101_words(plain.timeline) == [["l1", "l2", "l3"]])
    #expect(PhoneTalk(talkID: "x", startedMs: 0, title: "", firstLine: "", ideaCount: 0, lengthMs: 0, parts: []).timeline.isEmpty)

    // The sample talk of the pictures: the idea sits before the "Saved." that follows it.
    let pricing = PhoneTalksSample.talkValues
    guard case .parts(let sample) = pricing.content else {
        Issue.record("the sample talk has no parts")
        return
    }
    #expect(sample.count == 2)
    let second = sample[1].items
    let card = second.firstIndex { if case .idea = $0 { true } else { false } }
    let saved = second.firstIndex { if case .line(let line) = $0 { line.text.hasPrefix("Saved.") } else { false } }
    #expect(card != nil && saved != nil && card! + 1 == saved!)
}

@Test func a1101_theRowsOfTheTalksList() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 22, hour: 18, minute: 0)))
    func ms(_ minutesAgo: Double) -> Int64 { PhoneIdea.milliseconds(now.addingTimeInterval(-minutesAgo * 60)) }
    let running = PhoneTalk(
        talkID: "a", startedMs: ms(3 * 24 * 60), title: "Voice agent architecture", firstLine: "Can the host run it?", ideaCount: 3,
        lengthMs: 12 * 60_000 + 20_000, parts: [PhoneTalkPart(part: 3, startedMs: ms(2), endedMs: 0, endReason: .unspecified, summary: "")])
    let untitled = PhoneTalk(
        talkID: "b", startedMs: ms(26 * 60), title: " ", firstLine: "Leagues for small gyms?", ideaCount: 1, lengthMs: 45_000,
        parts: [PhoneTalkPart(part: 1, startedMs: ms(26 * 60), endedMs: ms(26 * 60 - 1), endReason: .agent, summary: "")])
    let long = PhoneTalk(
        talkID: "c", startedMs: ms(9 * 24 * 60), title: "", firstLine: "", ideaCount: 0, lengthMs: 65 * 60_000,
        parts: [PhoneTalkPart(part: 1, startedMs: ms(9 * 24 * 60), endedMs: ms(9 * 24 * 60 - 65), endReason: .agent, summary: "")])
    let sections = TalksPage.sections([running, untitled, long], now: now, calendar: calendar)
    #expect(sections.map(\.title) == ["Today", "Yesterday", "Earlier"], "by the start of the last part")
    let rows = sections.flatMap(\.rows)
    #expect(rows.map(\.title) == ["Voice agent architecture", "Leagues for small gyms?", "A talk with no words yet"], "the title, else the first line")
    #expect(rows.map(\.detail) == ["12 min · 3 ideas", "45 s · 1 idea", "1 h 5 min"])
    #expect(rows.map(\.running) == [true, false, false])
    #expect(rows[1].age == "1d")
    #expect(TalksPage.spoken(rows[0]) == "Voice agent architecture, 12 min · 3 ideas, talking now")
    #expect(TalkRowView.now == "Now")

    #expect(PhoneTalk.length(ms: 59_999) == "59 s")
    #expect(PhoneTalk.length(ms: 89_000) == "1 min" && PhoneTalk.length(ms: 91_000) == "2 min")
    #expect(PhoneTalk.length(ms: 120 * 60_000) == "2 h")

    // The dividers of a talk.
    func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: 5)) ?? now }
    #expect(PhoneTalk.relative(at(22, 14), now: now, calendar: calendar) == "today at 14:05")
    #expect(PhoneTalk.relative(at(21, 9), now: now, calendar: calendar) == "yesterday at 09:05")
    #expect(PhoneTalk.relative(at(18, 9), now: now, calendar: calendar) == "Wednesday at 09:05")
    #expect(PhoneTalk.relative(at(3, 9), now: now, calendar: calendar) == "3 November at 09:05")

    // The head counts the talks on the Talks page.
    var values = PhoneIdeasSample.talksPage
    #expect(values.page == .talks && values.talksSummary == "6 talks")
    values.talks = []
    #expect(values.talksSummary == "No talks yet")
    #expect(IdeasNote.notConnected(host: "charlot").text(.talks) == "Talks kept on charlot show here when it is connected.")
    #expect(IdeasNote.loading.text(.talks) == "Loading your talks…")
    #expect(IdeasNote.notConnected(host: "charlot").text == "Ideas kept on charlot show here when it is connected.")
}

@Test func a1101_anIdeaOfATalkLinksToIt() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 22, hour: 18, minute: 0)))
    let started = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 14, minute: 22)))
    var idea = PhoneIdea(
        ideaID: "i", title: "Price per seat", body: "", summary: "", transcript: "", source: "voice", createdMs: PhoneIdea.milliseconds(now),
        talkID: "talk-1")
    let linked = IdeaValues.of(idea, pending: false, refused: nil, transcript: .lines([]), now: now, talkStarted: started, calendar: calendar)
    #expect(linked.talk == IdeaTalkLink(talkID: "talk-1", text: "From the talk of Saturday 21 November at 14:22"))
    // With no talk known on the phone, its own date.
    let own = IdeaValues.of(idea, pending: false, refused: nil, transcript: .lines([]), now: now, calendar: calendar)
    #expect(own.talk?.text == "From the talk of Sunday 22 November at 18:00")
    idea.talkID = ""
    #expect(IdeaValues.of(idea, pending: false, refused: nil, transcript: .lines([]), now: now).talk == nil, "a typed idea or one of version 1")

    // The pending file never holds the talk: only the host sets it.
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let file = PendingIdeasFile(folder: temp.folder)
    idea.talkID = "talk-1"
    try file.write([idea])
    #expect(try file.load().first?.talkID == "")
    var answered = BNIdea()
    answered.talkID = "talk-1"
    #expect(PhoneIdea(answered).talkID == "talk-1")
}

@MainActor @Test func a1101_theFixtureHostHoldsTalksSettingsAndVoices() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    let (store, talk) = PhoneRoot.ideasParts(model: model, folder: temp.folder)
    let suite = "a1101.\(BastionID.make())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.start()
    await phoneEventually("both lists come with the connection") { store.list == .loaded && store.talksList == .loaded }
    #expect(store.talks.map(\.talkID) == PhoneTalksSample.whole.map(\.talkID), "newest first by the last part")
    #expect(store.talks.allSatisfy { $0.parts.count == 1 && $0.lines.isEmpty && $0.ideas.isEmpty }, "a list holds the last part only")

    let pricing = try await store.readTalk(PhoneTalksSample.pricingID)
    #expect(pricing.parts.map(\.part) == [1, 2] && pricing.lines.count == 15 && pricing.ideas.count == 1)
    #expect(pricing.ideas.first?.transcript == "")
    await #expect(throws: IdeasError.refused("The fixture host holds no such talk.")) { try await store.readTalk(BastionID.make()) }

    // An idea of a talk: its transcript is the lines of the talk.
    let leagues = try await store.read(PhoneIdeasSample.leaguesID)
    #expect(leagues.talkID == PhoneTalksSample.leaguesID)
    #expect(leagues.transcript == PhoneIdeasSample.leaguesTranscript.joined(separator: "\n"))

    // The settings came at the ready: the defaults of a host that has none.
    await phoneEventually("the settings are read") { talk.settings.read }
    #expect(talk.settings.settings.voiceName == "Emma" && talk.settings.settings.music == .more)
    talk.settings.setMusic(.little)
    await phoneEventually("stored on the host") { talk.settings.settings.stored }
    await talk.settings.loadVoices()
    #expect(talk.settings.voices.map(\.name).first == "Emma" && talk.settings.voices.count == PhoneVoicesSample.voices.count)

    // A talk on a host with no voice key ends with the host's line.
    let started = VoiceTalk(store: store, settings: talk.settings, permission: { true }, makeSound: { A1101Sound() })
    started.start()
    await phoneEventually("the talk ends") { started.end != nil }
    #expect(started.end == .failed("Voice is off on this host. Run: bastion voice key"))
    #expect(started.resumable, "Resume tries it again")
    await model.stop()
}

@MainActor @Test func a1101_theNewScreensOpenByName() {
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "ideas-talks"]) == .ideasTalks)
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "ideas-offline"]) == .ideasOffline)
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "talk"]) == .talk)
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "voice"]) == .voice)
    #expect(PhoneRoot.path(for: ["--screen", "talk"]) == [])
    #expect(PhoneIdeasSample.offline.stale && !PhoneIdeasSample.offline.talk.available)
    #expect(PhoneIdeasSample.talksPage.talk.resumable && PhoneIdeasSample.talksPage.talk.end == .agent)
}

#if os(macOS)
@MainActor @Test func a1101_theNewScreensDraw() throws {
    for screen in [PhoneScreen.ideasTalks, .ideasOffline, .talk, .voice] {
        let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: screen)))
        expectThemePicture(bitmap, screen.rawValue, colors: 40)
    }
    // The sheet alone, as it is presented, on its surface.
    let sheet = try phonePicture(VoiceSheet(values: PhoneVoicesSample.sheet))
    expectThemePicture(sheet, "voice sheet", colors: 20)
    var offline = PhoneVoicesSample.sheet
    offline.ready = false
    let dimmed = try phonePicture(VoiceSheet(values: offline))
    expectThemePicture(dimmed, "voice sheet, not ready", colors: 20)
}
#endif
