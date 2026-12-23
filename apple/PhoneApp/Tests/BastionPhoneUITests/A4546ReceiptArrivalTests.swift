import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// Let host events race the command reply on the same paired connection.
private struct A4546Dialer: TransportDialer {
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
            _ = try await base.host.answer(base.dial, message)
            var response = BNHostMessage()
            response.commandResult = try await script.run(.listAsks(request))
            response.commandResult.commandID = command.commandID
            await base.wire.push(try FrameCodec.encode(response))
        }

        func receive() async throws -> Data? { try await base.receive() }
        func close() async { await base.close() }
    }
}

@MainActor private final class A4546Visit {
    var id = UUID()
    var note: BuildStartedNote?
    var opened: [String] = []
    var binding: Binding<BuildStartedNote?> {
        Binding(get: { self.note }, set: { self.note = $0 })
    }
}

private enum A4546Arrival: CaseIterable, Sendable {
    case during, after, workspaceFirst, missing, invalid, wrongWorkspace, otherChat, otherWorkspace
    case reverted, replaced, disappeared, changedHost, changedVisit, stillAbsent
}

@MainActor @Test(arguments: A4546Arrival.allCases)
private func a4546_bookmarkKeepsOnlyTheExactPendingDestination(_ scenario: A4546Arrival) async throws {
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
    if scenario == .workspaceFirst { snapshot.workspaces = [space] }
    await host.set(snapshot: snapshot)

    let server = A1501Host()
    let script = server.seam
    let model = PhoneModel(
        records: temp.records, pairing: temp.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A4546Dialer(host: host, endpoint: $0, script: script) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    defer { server.release(); Task { await model.stop() } }
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Ready Mac") { model.hosts.first?.work.projects.count == 1 && model.hosts.first?.catchingUp == false }
    var seam = IdeasHost.firstRecord(of: model)
    seam.run = script.run
    let defaults = try #require(UserDefaults(suiteName: temp.url.lastPathComponent))
    let store = XStore(host: seam, defaults: defaults, videos: temp.url.appendingPathComponent("videos"))
    store.selectHost(record.id)
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: seam, x: store)
    var ask = BNAsk()
    server.answer = { body in
        switch body {
        case .startBuild(let request):
            ask.askID = request.askID
            ask.sourceID = request.xPostID
            ask.door = "x_post"
            ask.agent = request.agent
            ask.projectID = request.projectID
            ask.deviceID = record.deviceID
            ask.createdMs = 2
            ask.state = "starting"
            return .ask(ask)
        case .listAsks: return .asks(.with { $0.asks = [ask] })
        default: return A1803Host.samples(body)
        }
    }
    await store.refreshPosts()
    let post = try #require(store.posts.first)
    let visit = A4546Visit()
    let receipt = PhoneBuildReceipt(model: model, ideas: ideas, visit: { (visit.id, [.post(post.id)]) }, openChat: { row, id in
        #expect(row.recordID == record.id && row.workspace.id == space.workspaceID)
        visit.opened.append(id)
    })
    let request = BuildRequest(source: .xPost(post.id), projectID: project, agent: chat.agent, note: "",
                               version: store.buildVersion, projectName: "bastion")
    let id = BastionID.make()
    try await BuildStartedNote.start(request, id, choices: store.buildChoices, receipt: receipt, in: visit.binding) {
        try await store.startBuild(request, askID: id)
    }
    let note = try #require(visit.note)
    try #require(note.receipt != nil)
    ask.state = "started"
    ask.workspaceID = scenario == .missing ? "" : space.workspaceID
    ask.chatID = scenario == .invalid ? "invalid" : chat.chatID
    func checks() -> Int {
        server.commands.count(where: { if case .listAsks = $0 { true } else { false } })
    }
    func arrive() async throws {
        if scenario != .workspaceFirst { try await host.pushHostEvent(.with { $0.workspaceUpserted = space }) }
        var other = chat
        other.chatID = BastionID.make()
        other.activeMs += 1
        try await host.pushHostEvent(.with { $0.chatUpserted = other })
        try await host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("Chat arrived") { model.hosts.first?.work.chats.contains(chat) == true }
        if scenario == .otherChat { ask.chatID = other.chatID }
    }
    #expect(checks() == 0)
    server.holds = { if case .listAsks = $0 { true } else { false } }
    let reading = Task { await receipt.open(note, in: visit.binding) }
    await phoneEventually("Waiting on the explicit read") { server.waiting == 1 }
    if [A4546Arrival.during, .replaced, .disappeared, .wrongWorkspace].contains(scenario) {
        if scenario == .wrongWorkspace { chat.workspaceID = BastionID.make() }
        try await arrive()
    }
    server.release()
    await reading.value
    #expect(checks() == 1 && visit.opened.isEmpty)
    let next = try #require(visit.note)
    #expect(next.message?.contains("Asks") == true)
    if [A4546Arrival.invalid, .missing, .wrongWorkspace].contains(scenario) {
        #expect(next.receipt == nil)
        return
    }
    let pending = try #require(next.receipt)
    #expect(pending.arrival?.workspaceID == space.workspaceID && pending.arrival?.chatID == chat.chatID)
    switch scenario {
    case .after, .workspaceFirst, .otherChat: try await arrive()
    case .otherWorkspace: ask.workspaceID = BastionID.make()
    case .reverted: ask.state = "starting"
    case .changedHost: store.selectHost(nil)
    case .changedVisit: visit.id = UUID()
    case .replaced:
        var replacement = chat
        replacement.createdMs += 1
        try await host.pushHostEvent(.with { $0.chatUpserted = replacement })
        await phoneEventually("Replacement arrived") { model.hosts.first?.work.chats.contains(replacement) == true }
    case .disappeared:
        try await host.pushHostEvent(.with { $0.chatRemoved.id = chat.chatID })
        await phoneEventually("Target was removed") { model.hosts.first?.work.chats.count == 1 }
    default: break
    }
    #expect(checks() == 1 && visit.opened.isEmpty)
    let stale = [A4546Arrival.changedHost, .changedVisit, .replaced, .disappeared].contains(scenario)
    #expect(receipt.isCurrent(pending) == !stale)
    await receipt.open(next, in: visit.binding)
    #expect(checks() == (stale ? 1 : 2))
    #expect(server.commands.count(where: { if case .startBuild = $0 { true } else { false } }) == 1)
    if [A4546Arrival.during, .after, .workspaceFirst].contains(scenario) {
        #expect(visit.opened == [chat.chatID] && visit.note == nil)
    } else {
        #expect(visit.opened.isEmpty && visit.note?.message?.contains("Asks") == true)
        #expect((visit.note?.receipt != nil) == (scenario == .stillAbsent))
    }
}
