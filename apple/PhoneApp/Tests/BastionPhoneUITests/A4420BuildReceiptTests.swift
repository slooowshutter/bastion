import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// Route the explicit check through the same scripted host as start_build.
private struct A4420Dialer: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?
    let script: IdeasHost

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Replies(base: PhoneTestTransport(host: host, dial: dial, wire: wire), script: script)
    }

    private struct Replies: Transport {
        let base: PhoneTestTransport
        let script: IdeasHost

        func send(_ frame: Data) async throws {
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command)? = message.body, case .listAsks(let request)? = command.body else {
                return try await base.send(frame)
            }
            var reply = BNHostMessage()
            reply.commandResult = try await script.run(.listAsks(request))
            reply.commandResult.commandID = command.commandID
            await base.wire.push(try FrameCodec.encode(reply))
        }
        func receive() async throws -> Data? { try await base.receive() }
        func close() async { await base.close() }
    }
}

@MainActor private final class A4420Visit {
    var id = UUID()
    var opened: [String] = []
    var note: BuildStartedNote?
    var binding: Binding<BuildStartedNote?> {
        Binding(get: { self.note }, set: { self.note = $0 })
    }
}

private enum A4420Outcome: CaseIterable, Sendable {
    case ready, dismissed, left, changedProject, changedAgent, failed
}

@MainActor @Test(arguments: A4420Outcome.allCases)
private func a4420_slowBuildWaitsForAnotherExplicitCheckOnTheSameVisit(_ outcome: A4420Outcome) async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try temp.records.save([record])
    let project = BastionID.make()
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    snapshot.projects[0].kind = .git
    snapshot.projects[0].projectID = project
    snapshot.projects[0].createdMs = 1
    snapshot.agents = AgentSamples.agents
    var space = snapshot.workspaces.removeFirst()
    space.projectID = project
    space.createdMs = 3
    var chat = snapshot.chats.removeFirst()
    chat.agent = "claude"
    chat.createdMs = 4
    chat.activeMs = 5
    await host.set(snapshot: snapshot)

    let server = A1501Host()
    let script = server.seam
    let model = PhoneModel(
        records: temp.records, pairing: temp.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A4420Dialer(host: host, endpoint: $0, script: script) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    defer { server.release(); Task { await model.stop() } }
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Ready project") { model.hosts.first?.work.projects.count == 1 && model.hosts.first?.catchingUp == false }
    var seam = IdeasHost.firstRecord(of: model)
    seam.run = script.run
    let defaults = try #require(UserDefaults(suiteName: temp.url.lastPathComponent))
    let store = XStore(host: seam, defaults: defaults, videos: temp.url.appendingPathComponent("videos"))
    store.selectHost(record.id)
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: seam, x: store)
    let idea = a1501_stored(a1001_sample("Trail map").command)
    var ask = BNAsk()
    server.answer = { body in
        switch body {
        case .listIdeas: return .ideas(.with { $0.ideas = [idea] })
        case .startBuild(let start):
            ask.askID = start.askID
            ask.door = "idea"
            ask.sourceID = start.ideaID
            ask.projectID = start.projectID
            ask.agent = start.agent
            ask.deviceID = record.deviceID
            ask.state = "starting"
            ask.createdMs = 2
            return .ask(ask)
        case .listAsks: return .asks(.with { $0.asks = [ask] })
        default: return A1803Host.samples(body)
        }
    }
    func checks() -> Int {
        server.commands.count(where: { if case .listAsks = $0 { true } else { false } })
    }
    await ideas.refresh()
    let visit = A4420Visit()
    let receipt = PhoneBuildReceipt(model: model, ideas: ideas, visit: { (visit.id, [.idea(idea.ideaID)]) }, openChat: { row, id in
        #expect(row.recordID == record.id && row.workspace.id == space.workspaceID)
        visit.opened.append(id)
    })
    let request = BuildRequest(source: .idea(idea.ideaID), projectID: project, agent: chat.agent, note: "",
                               version: store.buildVersion, projectName: "bastion")
    let id = BastionID.make()
    try await BuildStartedNote.start(request, id, choices: store.buildChoices, receipt: receipt, in: visit.binding) {
        try await store.startBuild(request, askID: id)
    }
    let initial = try #require(visit.note)
    let verified = try #require(initial.receipt)
    #expect(checks() == 0 && visit.opened.isEmpty)
    await receipt.open(initial, in: visit.binding)
    let waiting = try #require(visit.note)
    #expect(waiting.message?.contains("Still starting") == true && waiting.receipt == verified)
    let unverified = A4420Visit()
    BuildStartedNote.show(waiting, in: visit.binding, for: 0)
    BuildStartedNote.show(BuildStartedNote(askID: id, project: "bastion"), in: unverified.binding, for: 0)
    await phoneEventually("Unverified notice expired") { unverified.note == nil }
    #expect(visit.note == waiting && !waiting.checking)

    try await host.pushHostEvent(.with { $0.workspaceUpserted = space })
    try await host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("New chat reached the phone") { model.hosts.first?.work.chats.contains(chat) == true }
    ask.state = outcome == .failed ? "failed" : "started"
    ask.workspaceID = space.workspaceID
    ask.chatID = chat.chatID
    #expect(checks() == 1 && visit.opened.isEmpty && receipt.isCurrent(verified))
    server.holds = { if case .listAsks = $0 { true } else { false } }
    let action = Task { await receipt.open(waiting, in: visit.binding) }
    await phoneEventually("Second explicit read") { server.waiting == 1 }
    let checking = try #require(visit.note)
    waiting.dismiss(in: visit.binding)
    await receipt.open(waiting, in: visit.binding)
    await receipt.open(checking, in: visit.binding)
    #expect(checking.checking && visit.note == checking && server.waiting == 1)
    switch outcome {
    case .dismissed:
        checking.dismiss(in: visit.binding)
        #expect(visit.note == nil)
    case .left:
        visit.id = UUID()
        #expect(!receipt.isCurrent(verified))
    case .changedProject:
        var changed = snapshot.projects[0]
        changed.originURL = "https://example.test/different"
        try await host.pushHostEvent(.with { $0.projectUpserted = changed })
        await phoneEventually("Changed origin") { model.hosts.first?.work.projects.contains(changed) == true }
        #expect(!receipt.isCurrent(verified))
    case .changedAgent:
        var changed = try #require(snapshot.agents.first { $0.agentID == chat.agent })
        changed.command.append("--different")
        try await host.pushHostEvent(.with { $0.agentUpserted = changed })
        await phoneEventually("Changed launch") { model.hosts.first?.work.agents.contains(changed) == true }
        #expect(!receipt.isCurrent(verified))
    case .ready, .failed: break
    }
    server.release()
    await action.value
    await receipt.open(waiting, in: visit.binding)
    #expect(checks() == 2)
    #expect(server.commands.count(where: { if case .startBuild = $0 { true } else { false } }) == 1)
    #expect(visit.opened == (outcome == .ready ? [chat.chatID] : []))
    #expect(visit.note?.receipt == nil)
    if outcome == .ready || outcome == .dismissed { #expect(visit.note == nil) }
    if outcome == .failed { #expect(visit.note?.message?.contains("Asks") == true) }
}
