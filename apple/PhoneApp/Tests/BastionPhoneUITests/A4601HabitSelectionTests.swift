import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private func project4601() -> BNProject {
    .with {
        $0.projectID = BastionID.make()
        $0.organizationID = BastionID.make()
        $0.kind = .git
        $0.name = "Café"
        $0.createdMs = 1
    }
}

@Test func a4601_reorderingPreservesAVisitButChangingAProjectOrItsMultiplicityDoesNot() {
    let first = project4601(), other = project4601()
    let same = PhoneHabitSelection.sameProjects
    #expect(same([first, other], [other, first]))
    #expect(same([first, first, other], [other, first, first]))
    #expect(!same([first, other], [first, first]))
    #expect(!same([first], [first, first]))
    #expect(!same([first], []))
    var changed = first
    changed.name = "Cafe\u{301}"
    #expect(changed.name == first.name)
    #expect(!same([first], [changed]))
    changed = first
    changed.chief = true
    #expect(!same([first], [changed]))
    changed = first
    changed.createdMs += 1
    #expect(!same([first], [changed]))
    changed = first
    changed.organizationID = other.organizationID
    #expect(!same([first], [changed]))
    changed = first
    changed.kind = .folder
    #expect(!same([first], [changed]))
    changed = first
    changed.originURL = "https://example.org/other"
    #expect(!same([first], [changed]))
}

#if os(macOS)
private actor A4601Reads {
    private(set) var count = 0
    private var pending: [(String, PhoneTestWire)] = []

    func receive(_ id: String, on wire: PhoneTestWire) {
        count += 1
        pending.append((id, wire))
    }

    func answer(for project: BNProject? = nil) async throws {
        guard !pending.isEmpty else { throw PhoneTestFailure("No Habits request") }
        let (id, wire) = pending.removeFirst()
        var reply = BNHostMessage()
        reply.commandResult.commandID = id
        reply.commandResult.habitBook.checkedMs = 3
        if let project {
            reply.commandResult.habitBook.revision = BastionID.make()
            reply.commandResult.habitBook.habits = [.with {
                $0.createdMs = 2
                $0.task.habitID = BastionID.make()
                $0.task.name = "Weekly report"
                $0.task.projectID = project.projectID
                $0.task.projectCreatedMs = project.createdMs
                $0.task.projectName = project.name
            }]
        }
        await wire.push(try FrameCodec.encode(reply))
    }
}

private struct A4601Dialer: TransportDialer {
    let host: PhoneTestHost
    let reads: A4601Reads
    var endpoint: URL? { phoneTestURL }

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), reads: reads)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let reads: A4601Reads

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, case .listHabits? = command.body {
                await reads.receive(command.commandID, on: inner.wire)
            } else {
                try await inner.send(frame)
            }
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor @Test func a4601_mountedSheetRetiresHeldReadsAndActionsAcrossProjectAndConnectionChanges() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost(), reads = A4601Reads()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    var project = project4601()
    snapshot.projects = [project]
    snapshot.workspaces[0].projectID = project.projectID
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in record.colorHex }, build: "test", makeDialer: { _ in A4601Dialer(host: host, reads: reads) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let row = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                              address: PairingAddress.text(of: record.endpoint), link: .connected)
    @MainActor func selection() -> PhoneHabitSelection? {
        PhoneHabitSelection(model, machines: [row], selectedID: row.id)
    }
    await phoneEventually("verified Mac") { selection() != nil }
    let initial = try #require(selection())
    let sheet = PhoneHabitSheet(model: model, machines: [row], selectedID: row.id)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet.environment(\.scenePhase, .active), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    @MainActor func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "habits." + id }
    }
    @MainActor func waitForRead(_ count: Int) async {
        await phoneEventually("one Habits read for visit \(count)") {
            root.layoutSubtreeIfNeeded()
            return await reads.count == count
        }
    }

    await waitForRead(1)
    try await reads.answer(for: project)
    await phoneEventually("initial report") { node("run") != nil }
    let retained = try #require(node("run"))
    var chat = snapshot.chats[0]
    chat.title = "Unrelated change"
    try await host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("chat changed") { model.hosts.first?.work.chats.first?.title == chat.title }
    #expect(selection() == initial)
    #expect(node("run") != nil)
    #expect(await reads.count == 1)

    project.name = "Cafe\u{301}"
    try await host.pushHostEvent(.with { $0.projectUpserted = project })
    await waitForRead(2)
    #expect(selection() != initial)
    #expect(node("run") == nil)
    _ = retained.press()

    // Finish the old read only after the original project has been replaced.
    let renamed = try #require(selection())
    project.createdMs += 1
    try await host.pushHostEvent(.with { $0.projectUpserted = project })
    await phoneEventually("new project identity") { selection()?.projects.first?.createdMs == project.createdMs }
    #expect(selection() != renamed)
    try await reads.answer(for: renamed.projects.first)
    await waitForRead(3)
    #expect(node("new") == nil && node("run") == nil)
    try await reads.answer(for: project)
    await phoneEventually("new project report") { node("run") != nil }

    project.chief = true
    try await host.pushHostEvent(.with { $0.projectUpserted = project })
    await waitForRead(4)
    try await reads.answer(for: project)
    await phoneEventually("unavailable Chief project") { node("new") != nil && node("run") == nil }

    try await host.pushHostEvent(.with { $0.projectRemoved.id = project.projectID })
    await waitForRead(5)
    try await reads.answer()
    await phoneEventually("removed project") { selection()?.projects.isEmpty == true && node("new") != nil }
    let previous = try #require(selection())
    snapshot.projects = []
    await host.set(snapshot: snapshot)
    await host.dropAll()
    await waitForRead(6)
    try await reads.answer()
    await phoneEventually("the same Mac reconnected") { selection()?.link != previous.link && node("new") != nil }
    #expect(await reads.count == 6)
    let writes = await host.commands.filter { if case .changeHabit = $0 { true } else { false } }
    #expect(writes.isEmpty)
}
#endif
