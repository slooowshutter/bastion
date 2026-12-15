import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

// Only checked replies wait. Progress and all other commands use the live fixture transport.
private struct Dialer84: TransportDialer {
    let host: PhoneTestHost
    let held: A707HeldResults
    let endpoint: URL?

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), held: held)
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport
        let held: A707HeldResults

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .answerCurrentTest = message.command.body {
                await held.watch(message.command.commandID)
            }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? {
            while let data = try await inner.receive() {
                if await held.keep(data, from: inner.wire) { continue }
                return data
            }
            return nil
        }
        func close() async { await inner.close() }
    }
}

@MainActor private final class Scene84 {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let record: HostRecord
    let model: PhoneModel
    let held: A707HeldResults
    let snapshot: BNHostSnapshot
    let answers = NeedsYouAnswers()
    var visiting = UUID()
    var covered = false
    var expanded = true
    var report: String?
    var opened: URL?
    var navigated = false

    init() async throws {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        var snapshot = phoneSnapshot(workspace: BastionID.make())
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        snapshot.workspaces[0].createdMs = 2
        var item = BNTestItem()
        item.id = "menu"
        item.title = "Check the menu"
        item.steps = ["Open the menu", "Choose Settings", "Choose Close"]
        item.expect = "Settings closes"
        item.url = "https://example.test/menu"
        item.answer = .open
        var progress = BNWorkspaceProgress()
        progress.workspaceID = snapshot.workspaces[0].workspaceID
        progress.tests = [item]
        progress.updatedMs = 3
        snapshot.workspaceProgress = [progress]
        await host.set(snapshot: snapshot)
        let held = A707HeldResults()
        self.host = host
        self.held = held
        self.folder = folder
        self.snapshot = snapshot
        self.record = record
        model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { Dialer84(host: host, held: held, endpoint: $0) },
            hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        await phoneEventually("paired Mac") { self.model.agentSource(on: record.id) != nil }
    }

    func stop() async {
        await model.stop()
        folder.remove()
    }

    var needs: PhoneHomeNeeds {
        PhoneHomeNeeds(.of(hosts: model.hosts, facts: [:], answers: answers.state, now: Date(), model: model), machines: [])
    }

    var visit: PhoneHomeTestVisit {
        let id = visiting
        return PhoneHomeTestVisit(id: id, model: model, answers: answers,
                                  visible: { self.visiting == id && !self.covered }, report: { self.report = $0 })
    }

    var receipt: UUID? { answers.confirmedTest(in: model, homeVisit: visiting) }

    func requests() async -> [BNAnswerCurrentTest] {
        await host.commands.compactMap {
            if case .answerTestItem = $0 { Issue.record("Unchecked answer") }
            if case .answerCurrentTest(let request) = $0 { return request }
            return nil
        }
    }

    func finish(failed: Bool = false) async throws {
        try await held.releaseFirst(asError: failed)
        await phoneEventually("checked reply") { self.answers.state.sending.isEmpty }
    }

    func post(_ event: BNHostEvent) async throws {
        try await host.pushHostEvent(event)
        let seq = await host.hostSeq
        await phoneEventually("current progress") { self.model.hosts.first?.host.seq == seq }
    }
}

@MainActor @Test
func a4084_onePendingAnswerAcrossHomeAndNeedsYouAndOneReceiptOnlyAfterSuccess() async throws {
    let scene = try await Scene84()
    defer { Task { await scene.stop() } }
    let test = try #require(scene.needs.items.first?.test)
    let home = scene.visit
    home.works(test) { true }
    home.works(test) { true }
    scene.answers.send(.later, note: "", for: test, model: scene.model)
    await phoneEventually("one pending answer") { await scene.held.count == 1 }
    #expect(scene.needs.items.first?.test?.sending == .works)
    #expect(scene.receipt == nil)
    var expected = try #require(test.target?.request)
    expected.answer.answer = .works
    #expect(await scene.requests() == [expected])
    try await scene.finish(failed: true)
    #expect(scene.receipt == nil)
    #expect(scene.needs.items.first?.test?.failure == "Answer unconfirmed. Check the latest test on this Mac before trying again.")
    scene.answers.testVisit(true)
    scene.answers.send(.later, note: "", for: test, model: scene.model)
    home.works(test) { true }
    await phoneEventually("one answer from Needs you") { await scene.held.count == 1 }
    #expect(scene.needs.items.first?.test?.sending == .later)
    try await scene.finish(failed: true)
    scene.answers.testVisit(false)
    home.works(test) { true }
    await phoneEventually("explicit retry") { await scene.held.count == 1 }
    var progress = scene.snapshot.workspaceProgress[0]
    progress.updatedMs += 1
    progress.tests = []
    try await scene.post(.with { $0.workspaceProgressUpserted = progress })
    #expect(scene.needs.items.isEmpty && scene.receipt == nil)
    try await scene.finish()
    let receipt = try #require(scene.receipt)
    #expect(scene.answers.confirmedTest(in: scene.model) == nil)
    #expect(scene.answers.confirmedTest(in: scene.model, homeVisit: UUID()) == nil)
    scene.answers.dismissTestReceipt(receipt)
    #expect(scene.receipt == nil)
    #expect(await scene.requests().map(\.answer.answer) == [.works, .later, .works])
}

@MainActor @Test
func a4084_noRetainedWorksAfterCollapseSheetPageChangeOrGenerationChange() async throws {
    let scene = try await Scene84()
    defer { Task { await scene.stop() } }
    let test = try #require(scene.needs.items.first?.test)
    let home = scene.visit
    home.works(test) { false }
    #expect(scene.answers.state.sending.isEmpty)
    home.works(test) { scene.expanded }
    scene.expanded = false
    await phoneEventually("collapsed before enqueue") { scene.answers.state.sending.isEmpty }
    home.works(test) { true }
    scene.covered = true
    await phoneEventually("covered before enqueue") { scene.answers.state.sending.isEmpty }
    home.works(test) { true }
    #expect(scene.answers.state.sending.isEmpty)
    scene.covered = false
    scene.visiting = UUID()
    home.works(test) { true }
    #expect(scene.answers.state.sending.isEmpty)
    let old = try #require(test.target)
    await scene.host.dropAll()
    await phoneEventually("reconnected Mac") {
        guard let next = scene.needs.items.first?.test?.target else { return false }
        return next.source != old.source
    }
    scene.visit.works(test) { true }
    let next = try #require(scene.needs.items.first?.test)
    let connection = try #require(scene.model.connection(ofRecord: scene.record.id))
    scene.model.add(scene.record)
    await phoneEventually("replaced connection") {
        connection !== scene.model.connection(ofRecord: scene.record.id) && scene.needs.items.first?.test?.target != nil
    }
    scene.visit.works(next) { true }
    #expect(scene.answers.state.sending.isEmpty)
    #expect(await scene.requests().isEmpty)
}

@MainActor @Test
func a4084_rejectsNewReadChangedFieldsBranchProjectAndAmbiguousOrMissingItem() async throws {
    let scene = try await Scene84()
    defer { Task { await scene.stop() } }
    let test = try #require(scene.needs.items.first?.test)
    let home = scene.visit
    var progress = scene.snapshot.workspaceProgress[0]
    progress.updatedMs += 1
    try await scene.post(.with { $0.workspaceProgressUpserted = progress })
    home.works(test) { true }
    let latest = try #require(scene.needs.items.first?.test)
    progress.tests[0].steps.reverse()
    try await scene.post(.with { $0.workspaceProgressUpserted = progress })
    home.works(latest) { true }
    let updated = try #require(scene.needs.items.first?.test)
    var workspace = scene.snapshot.workspaces[0]
    workspace.branch += "-other"
    try await scene.post(.with { $0.workspaceUpserted = workspace })
    home.works(updated) { true }
    let changed = try #require(scene.needs.items.first?.test)
    var project = scene.snapshot.projects[0]
    project.createdMs += 1
    try await scene.post(.with { $0.projectUpserted = project })
    home.works(changed) { true }
    let final = try #require(scene.needs.items.first?.test)
    progress.tests.append(progress.tests[0])
    try await scene.post(.with { $0.workspaceProgressUpserted = progress })
    #expect(scene.needs.items.allSatisfy { $0.test == nil })
    home.works(final) { true }
    progress.tests = []
    try await scene.post(.with { $0.workspaceProgressUpserted = progress })
    home.works(final) { true }
    #expect(scene.answers.state.sending.isEmpty)
    #expect(await scene.requests().isEmpty)
}

#if os(macOS)
@MainActor @Test
func a4084_mountedReviewRequiresExplicitExpansionAndExplicitWorks() async throws {
    let scene = try await Scene84()
    defer { Task { await scene.stop() } }
    let test = try #require(scene.needs.items.first?.test)
    let id = "home.test.\(test.recordID).\(test.workspaceID).\(test.itemID)"
    let list = PhoneHomeNeedsList(needs: scene.needs, expandInPlace: true, tests: scene.visit) { scene.navigated = true }
        .environment(\.openURL, OpenURLAction { url in
            Task { @MainActor in scene.opened = url }
            return .handled
        })
        .frame(width: 284)
    let (window, view) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ suffix: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id + suffix }
    }
    @MainActor func spoken(_ node: A3012Node) -> String? {
        let value: (() -> Any?)? = node.object.accessibilityValue
        return value?() as? String ?? node.object.accessibilityLabel?()
    }
    await phoneEventually("review visible") { node(".review") != nil }
    #expect(node(".works") == nil && node(".open") == nil)
    #expect(node(".review")?.press() == true)
    await phoneEventually("review expanded") { node(".works") != nil }
    #expect(node(".later") == nil && node(".doesNotWork") == nil)
    for (index, step) in test.steps.enumerated() {
        let row = try #require(node(".step.\(index + 1)"))
        #expect(spoken(row) == "\(index + 1). \(step)")
    }
    let expected = try #require(node(".expect"))
    #expect(spoken(expected) == "What to expect: Settings closes")
    #expect(node(".open")?.press() == true)
    await phoneEventually("checked link") { scene.opened?.absoluteString == "https://example.test/menu" }
    #expect(node(".review")?.press() == true)
    await phoneEventually("review collapsed") { node(".works") == nil && node(".open") == nil }
    #expect(!scene.navigated && scene.answers.state.sending.isEmpty)
    #expect(await scene.requests().isEmpty)
    #expect(node(".review")?.press() == true)
    await phoneEventually("review reopened") { node(".works") != nil }
    #expect(node(".works")?.press() == true)
    await phoneEventually("one checked request") { await scene.held.count == 1 }
    #expect(scene.receipt == nil)
    try await scene.finish()
    #expect(scene.receipt != nil && !scene.navigated)
    #expect(await scene.requests().count == 1)
}
#endif
