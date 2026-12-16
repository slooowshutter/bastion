import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private struct CheckedHomeDialer: TransportDialer {
    let host: PhoneTestHost
    let held: A707HeldResults
    let endpoint: URL?

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Paused(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), held: held)
    }

    struct Paused: Transport {
        let inner: PhoneTestTransport
        let held: A707HeldResults

        func send(_ frame: Data) async throws {
            if case .message(let m) = try FrameCodec.decodeFromClient(frame), case .answerCurrentTest = m.command.body {
                await held.watch(m.command.commandID)
            }
            try await inner.send(frame)
        }

        func receive() async throws -> Data? {
            while let reply = try await inner.receive() {
                if await held.keep(reply, from: inner.wire) { continue }
                return reply
            }
            return nil
        }

        func close() async { await inner.close() }
    }
}

@MainActor private final class HomeAnswersScene {
    let folder: PhoneTempFolder
    let model: PhoneModel
    let host: PhoneTestHost
    let held: A707HeldResults
    let answers = NeedsYouAnswers()
    var visitID = UUID()
    var covered = false
    var note: String?

    init() async throws {
        let host = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        let folder = try PhoneTempFolder().make()
        try folder.records.save([record])
        var snapshot = phoneSnapshot(workspace: BastionID.make())
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        snapshot.workspaces[0].createdMs = 2
        var progress = BNWorkspaceProgress()
        progress.workspaceID = snapshot.workspaces[0].workspaceID
        progress.updatedMs = 3
        progress.tests = [.with {
            $0.id = "detail"
            $0.title = "Review chart"
            $0.steps = ["Open Dashboard", "Tap the chart"]
            $0.answer = .open
        }]
        snapshot.workspaceProgress = [progress]
        await host.set(snapshot: snapshot)
        let held = A707HeldResults()
        self.host = host
        self.folder = folder
        self.held = held
        model = PhoneModel(records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
                           colorFor: { _ in "#4ade80" }, build: "test",
                           makeDialer: { CheckedHomeDialer(host: host, held: held, endpoint: $0) },
                           hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        await phoneEventually("Live test") { self.needs.items.first?.test?.target != nil }
    }

    func stop() async {
        await model.stop()
        folder.remove()
    }

    var needs: PhoneHomeNeeds {
        PhoneHomeNeeds(.of(hosts: model.hosts, facts: [:], answers: answers.state, now: Date(), model: model), machines: [])
    }

    var visit: PhoneHomeTestVisit {
        PhoneHomeTestVisit(id: visitID, model: model, answers: answers, visible: { [visitID] in
            self.visitID == visitID && !self.covered
        }, report: { _ in Issue.record("Unexpected interruption") })
    }

    var receipt: UUID? { answers.confirmedTest(in: model, homeVisit: visitID) }

    func requests() async -> [BNAnswerCurrentTest] {
        await host.commands.compactMap {
            if case .answerTestItem = $0 { Issue.record("Unchecked answer") }
            if case .answerCurrentTest(let checked) = $0 { return checked }
            return nil
        }
    }

    func finish(failed: Bool = false) async throws {
        await phoneEventually("One pending reply") { await self.held.count == 1 }
        #expect(receipt == nil)
        try await held.releaseFirst(asError: failed)
        await phoneEventually("Reply processed") { self.answers.state.sending.isEmpty }
    }
}

@MainActor @Test func a4585_failureOnlyAfterExplicitCurrentNoteAndAcknowledgement() async throws {
    let scene = try await HomeAnswersScene()
    defer { Task { await scene.stop() } }
    let test = try #require(scene.needs.items.first?.test)
    var expected = try #require(test.target?.request)
    let visit = scene.visit
    let unit = "⚠"
    let maximal = String(repeating: "x", count: Limits.testNoteMaxBytes - unit.utf8.count) + unit
    for invalid in ["", "  \n ", maximal + unit] {
        visit.sendNote(invalid, for: test) { invalid }
        #expect(scene.answers.state.sending.isEmpty)
    }
    scene.note = maximal
    visit.sendNote(maximal, for: test) { scene.note }
    visit.sendNote(maximal, for: test) { scene.note }
    visit.later(test) { true }
    scene.answers.send(.works, note: "", for: test, model: scene.model)
    #expect(scene.needs.items.first?.test?.sending == .doesNotWork)
    try await scene.finish(failed: true)
    #expect(scene.receipt == nil)
    let failure = try #require(scene.needs.items.first?.test?.failure)
    #expect(failure.contains("unconfirmed") && !failure.contains("a late fault") && !failure.contains(unit))
    expected.answer.answer = .doesNotWork
    expected.answer.note = maximal
    #expect(await scene.requests() == [expected])
    let next = try #require(scene.needs.items.first?.test)
    visit.sendNote(" Missing axis \n", for: next) { " Missing axis \n" }
    try await scene.finish()
    var updated = expected
    updated.answer.note = "Missing axis"
    #expect(await scene.requests() == [expected, updated])
    #expect(scene.receipt != nil && scene.needs.items.isEmpty)
    scene.visitID = UUID()
    #expect(scene.receipt == nil)
}

@MainActor @Test func a4585_retiredOrRewrittenInputCannotRequestAFix() async throws {
    let scene = try await HomeAnswersScene()
    defer { Task { await scene.stop() } }
    let test = try #require(scene.needs.items.first?.test)
    let visit = scene.visit
    let shown = "Café"
    for replacement in ["Cafe\u{301}", nil, "Other"] {
        scene.note = shown
        visit.sendNote(shown, for: test) { scene.note }
        scene.note = replacement
        await phoneEventually("Retired before the command") { scene.answers.state.sending.isEmpty }
    }
    visit.later(test) { true }
    scene.covered = true
    await phoneEventually("Sheet obscures the review") { scene.answers.state.sending.isEmpty }
    scene.covered = false
    scene.visitID = UUID()
    visit.sendNote(shown, for: test) { shown }
    scene.visit.later(test) { false }
    #expect(scene.answers.state.sending.isEmpty)
    let old = try #require(test.target)
    await scene.host.dropAll()
    await phoneEventually("Fresh generation") {
        guard let next = scene.needs.items.first?.test?.target else { return false }
        return next.source != old.source
    }
    scene.visit.sendNote(shown, for: test) { shown }
    scene.visit.later(test) { true }
    #expect(scene.answers.state.sending.isEmpty)
    #expect(await scene.requests().isEmpty)
}

#if os(macOS)
@MainActor @Test func a4585_moreAnswersOnTheMountedTestRequireASeparateTap() async throws {
    let scene = try await HomeAnswersScene()
    defer { Task { await scene.stop() } }
    let test = try #require(scene.needs.items.first?.test)
    let prefix = "home.test.\(test.recordID).\(test.workspaceID).\(test.itemID)."
    let list = PhoneHomeNeedsList(needs: scene.needs, expandInPlace: true, tests: scene.visit) {
        Issue.record("Left Home")
    }.frame(width: 284)
    let (window, view) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ suffix: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == prefix + suffix }
    }
    await phoneEventually("Review") { node("review") != nil }
    #expect(node("review")?.press() == true)
    await phoneEventually("Initial choices") { node("works") != nil && node("more") != nil }
    #expect(node("later") == nil && node("doesNotWork") == nil)
    #expect(node("more")?.press() == true)
    await phoneEventually("Explicit alternatives") { node("later") != nil && node("doesNotWork") != nil }
    let duration = Duration.seconds(Limits.testLaterFor).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    #expect(PhoneHomeTestAnswers.delay == duration)
    #expect(node("delay") != nil && node("send") == nil)
    #expect(node("doesNotWork")?.press() == true)
    await phoneEventually("Note required") { node("send") != nil && node("hint") != nil }
    #expect(node("cancel")?.press() == true)
    await phoneEventually("Cancelled") { node("more") != nil && node("send") == nil }
    #expect(await scene.requests().isEmpty)
    #expect(node("more")?.press() == true)
    await phoneEventually("Later available") { node("later") != nil }
    #expect(node("later")?.press() == true)
    try await scene.finish()
    var expected = try #require(test.target?.request)
    expected.answer.answer = .later
    #expect(await scene.requests() == [expected])
    #expect(scene.receipt != nil)
}
#endif
