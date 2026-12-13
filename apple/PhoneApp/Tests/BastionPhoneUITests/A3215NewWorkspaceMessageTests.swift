import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// The command reaches the actual fixture and only its acknowledgement is lost.
private struct A3215Dialer: TransportDialer {
    let source: FixtureDialer
    let dropReceipt: Bool
    var endpoint: URL? { source.endpoint }
    func dial() async throws -> any Transport {
        let wire = try await source.dial()
        if dropReceipt { return LostReceipt(wire: wire) }
        return wire
    }

    private struct LostReceipt: Transport {
        let wire: any Transport
        func send(_ frame: Data) async throws { try await wire.send(frame) }
        func close() async { await wire.close() }
        func receive() async throws -> Data? {
            guard let frame = try await wire.receive() else { return nil }
            if case .message(let message) = try FrameCodec.decodeFromHost(frame),
                case .commandResult(let receipt) = message.body, case .prompt = receipt.result { return nil }
            return frame
        }
    }
}

@MainActor private func a3215Fixture(_ folder: PhoneTempFolder, dropReceipt: Bool = false) async throws -> (PhoneWorkspaceStart, FixtureWorld) {
    let fixture = try FixtureHost.folder(in: folder.url)
    let world = FixtureWorld()
    let dialer = A3215Dialer(source: FixtureDialer(world: world), dropReceipt: dropReceipt)
    let model = PhoneModel(
        records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let flow = PhoneWorkspaceStart(model: model)
    await phoneEventually("paired projects") { flow.projects.count == 2 }
    let project = try #require(flow.projects.first { $0.id.projectID == "proj-fixture" })
    flow.select(project)
    await flow.loadModels()
    return (flow, world)
}

@MainActor @Test(arguments: [false, true])
func a3215_oneMessageInTheNewFirstChatEvenWhenTheReceiptIsLost(_ dropReceipt: Bool) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (flow, world) = try await a3215Fixture(folder, dropReceipt: dropReceipt)
    let model = try #require(flow.models.first { $0.agent == "claude" && $0.model == "sonnet" })
    flow.choice = model
    flow.draft = "  Review the setup\n"
    #expect(flow.canCreate)
    flow.create()
    flow.create()
    #expect(!flow.canCreate)
    await phoneEventually("first message accepted or the receipt was lost") { !flow.busy }
    #expect(flow.phase == (dropReceipt ? .stopped : .sent))
    #expect(flow.failure?.contains("Delivery was not confirmed") == true || !dropReceipt)
    #expect(flow.draft == "  Review the setup\n")
    flow.create()
    #expect(!flow.canCreate)
    let made = try #require(flow.workspace)
    #expect(made.state == .ready && made.projectID == "proj-fixture" && !made.branch.isEmpty)
    let chat = try #require(flow.chat)
    #expect(chat.workspaceID == made.workspaceID && chat.model == model.model)
    let listed = await world.hostState().snapshot
    #expect(listed.workspaces.filter { $0.workspaceID.hasPrefix("made-") }.count == 1)
    #expect(listed.chats.filter { $0.workspaceID == made.workspaceID }.map(\.chatID) == [chat.chatID])
    let events = await world.events(chat: chat.chatID) ?? []
    let prompts = events.compactMap { event -> BNPromptEvent? in
        if case .prompt(let prompt) = event.body, prompt.state == .accepted { return prompt }
        return nil
    }
    #expect(prompts.count == 1 && prompts.first?.blocks.map(\.text) == [flow.draft])
    if !dropReceipt {
        #expect(flow.destination == PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: made.workspaceID))
    }
    await flow.model.stop()
}

@MainActor @Test func a3215_projectDraftsLimitsAndLeavingSetupNeverSend() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (flow, world) = try await a3215Fixture(folder)
    let first = try #require(flow.target)
    let other = try #require(flow.projects.first { $0 != first })
    flow.draft = "  \n "
    #expect(!flow.canCreate)
    flow.draft = String(repeating: "é", count: Limits.promptTextMaxBytes / 2 + 1)
    #expect(!flow.canCreate && flow.validation != nil)
    flow.draft = "Keep my first draft"
    flow.choice = NewChatModel(agent: "absent", model: "none", name: "", agentName: "")
    #expect(!flow.canCreate)
    flow.select(other)
    #expect(flow.draft.isEmpty && flow.choice == nil)
    flow.select(first)
    await flow.loadModels()
    #expect(flow.draft == "Keep my first draft" && flow.canCreate)
    flow.create()
    await phoneEventually("setup in progress") { flow.phase == .settingUp }
    flow.stop()
    flow.create()
    #expect(flow.phase == .stopped && flow.draft == "Keep my first draft")
    let id = try #require(flow.workspace?.workspaceID)
    await phoneEventually("the Mac completed setup independently") {
        await world.hostState().snapshot.workspaces.contains { $0.workspaceID == id && $0.state == .ready }
    }
    let snapshot = await world.hostState().snapshot
    #expect(!snapshot.chats.contains { $0.workspaceID == id })
    #expect(flow.chat == nil && flow.failure != nil)
    await flow.model.stop()
}

@MainActor @Test func a3215_hostAndProjectCollisionsStaleTargetsAndUnconfirmedCreation() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let first = PhoneTestHost()
    let second = PhoneTestHost()
    var records: [HostRecord] = []
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    for (port, host) in [(7433, first), (7434, second)] {
        await host.set(snapshot: snapshot)
        let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/socket"))
        records.append(try await pairedRecord(id: "rec-\(port)", url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? second : first, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    let flow = PhoneWorkspaceStart(model: model)
    model.start()
    await phoneEventually("both Macs with matching project IDs") { flow.projects.count == 2 }
    let home = try #require(flow.projects.first { $0.id.recordID == records[0].id })
    let work = try #require(flow.projects.first { $0.id.recordID == records[1].id })
    flow.select(home)
    await flow.loadModels()
    flow.draft = "Stay on home"
    #expect(flow.canCreate)
    try await first.pushHostEvent(.with { $0.projectRemoved.id = home.id.projectID })
    await phoneEventually("the selected project left") { flow.validation != nil }
    flow.create()
    #expect(flow.phase == .editing && flow.draft == "Stay on home")
    flow.select(work)
    await flow.loadModels()
    #expect(flow.draft.isEmpty)
    flow.draft = "Only work"
    flow.create()
    await phoneEventually("unexpected response stops the attempt") { flow.phase == .stopped }
    flow.create()
    #expect(flow.draft == "Only work" && flow.failure?.contains("not confirmed") == true)
    func creates(_ host: PhoneTestHost) async -> Int {
        await host.commands.filter { if case .createWorkspace = $0 { return true }; return false }.count
    }
    #expect(await creates(first) == 0)
    #expect(await creates(second) == 1)
    await model.stop()
}

@MainActor @Test func a3215_setupFailureWrongWorkspaceUsedOrAmbiguousChatStopTheSequence() throws {
    var host = NeedsYouChiefSample.host
    var space = try #require(host.work.workspaces.first)
    host.work.workspaces = [space]
    #expect(try PhoneWorkspaceStart.confirmed(space, in: host) == space)
    host.work.workspaces[0].state = .failed
    #expect(throws: PhoneCreateError.self) { try PhoneWorkspaceStart.confirmed(space, in: host) }
    host.work.workspaces = [space]
    space.projectID = "elsewhere"
    #expect(throws: PhoneCreateError.self) { try PhoneWorkspaceStart.confirmed(space, in: host) }
    let first = BNChat.with {
        $0.chatID = "first"
        $0.workspaceID = space.workspaceID
        $0.state = .exited
    }
    host.work.chats = [first]
    #expect(try PhoneWorkspaceStart.firstChat(first, in: host) == first)
    host.work.chats[0].workspaceID = "elsewhere"
    #expect(throws: PhoneCreateError.self) { try PhoneWorkspaceStart.firstChat(first, in: host) }
    host.work.chats = [first, first]
    #expect(throws: PhoneCreateError.self) { try PhoneWorkspaceStart.firstChat(first, in: host) }
    host.work.chats = [first]
    host.work.chats[0].lastSeq = 1
    #expect(throws: PhoneCreateError.self) { try PhoneWorkspaceStart.firstChat(first, in: host) }
}

#if os(macOS)
import AppKit

@MainActor @Test func a3215_narrowMessageSheetOffersTheSameControlsAtLargestText() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let (flow, _) = try await a3215Fixture(folder)
    flow.draft = "Summarize the changes"
    let sheet = NewWorkspaceMessage(start: flow, open: { _, _ in Issue.record("Opening requires Create") })
        .frame(width: 320)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    let nodes = a3012Nodes(view)
    for id in ["close", "create", "target", "model", "prompt"] {
        #expect(nodes.contains { $0.id == "newWorkspace." + id })
    }
    #expect(flow.phase == .editing && flow.workspace == nil)
    await flow.model.stop()
}
#endif
