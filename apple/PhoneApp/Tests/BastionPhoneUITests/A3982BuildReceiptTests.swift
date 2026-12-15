import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// The host can hold the list_asks reply while the selected item or chat changes.
private struct A3982Transport: Transport {
    let base: PhoneTestTransport
    let script: IdeasHost

    func send(_ frame: Data) async throws {
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
              case .command(let command)? = message.body, case .listAsks(let request)? = command.body else {
            try await base.send(frame)
            return
        }
        _ = try await base.host.answer(base.dial, message)
        var reply = BNHostMessage()
        reply.commandResult = try await script.run(.listAsks(request))
        reply.commandResult.commandID = command.commandID
        await base.wire.push(try FrameCodec.encode(reply))
    }

    func receive() async throws -> Data? { try await base.receive() }
    func close() async { await base.close() }
}

private struct A3982Dialer: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?
    let script: IdeasHost

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A3982Transport(base: PhoneTestTransport(host: host, dial: dial, wire: wire), script: script)
    }
}

@MainActor private final class A3982Visit {
    var id = UUID()
    var path: [IdeasRoute] = []
    var opened: [String] = []
    var shown: BuildStartedNote?
    var binding: Binding<BuildStartedNote?> {
        Binding(get: { self.shown }, set: { self.shown = $0 })
    }
}

private enum A3982Case: CaseIterable, Sendable {
    case idea, post, starting, failed, unconfirmed, lostReply, refused, duplicateAsk, missingChat, wrongProject, wrongAgent
    case child, moved, archived, unknown, replaced, source, changedIdea, changedHost, generation, left, reselected, newerBuild, refresh
}

@MainActor @Test(arguments: A3982Case.allCases)
private func a3982_confirmedBuildOpensExactlyItsRecordedChatOnlyWhileCurrent(_ scenario: A3982Case) async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try temp.records.save([record])
    let workspace = BastionID.make()
    let tab = BastionID.make()
    let project = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: tab)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].projectID = project
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].projectID = project
    snapshot.workspaces[0].createdMs = 3
    if scenario == .archived { snapshot.workspaces[0].archivedMs = 4 }
    if scenario == .moved { snapshot.workspaces[0].moveID = BastionID.make() }
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 4
    snapshot.chats[0].activeMs = 5
    var first = snapshot.chats[0]
    first.chatID = BastionID.make()
    first.activeMs += 1
    snapshot.chats.append(first)
    if scenario == .child { snapshot.chats[0].parentChatID = first.chatID }
    if scenario == .unknown { snapshot.chats[0].state = .UNRECOGNIZED(1234) }
    await host.set(snapshot: snapshot)

    let server = A1501Host()
    let script = server.seam
    let model = PhoneModel(
        records: temp.records, pairing: temp.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A3982Dialer(host: host, endpoint: $0, script: script) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    defer { server.release(); Task { await model.stop() } }
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Ready Mac") { model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false }
    var seam = IdeasHost.firstRecord(of: model)
    seam.run = script.run
    let defaults = try #require(UserDefaults(suiteName: temp.url.lastPathComponent))
    let store = XStore(host: seam, defaults: defaults, videos: temp.url.appendingPathComponent("videos"))
    store.selectHost(record.id)
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: seam, x: store)
    var saved = a1501_stored(a1001_sample("Hill routes").command)
    let askID = BastionID.make()
    var answer = BNAsk()
    server.answer = { body in
        switch body {
        case .listIdeas: return .ideas(.with { $0.ideas = [saved] })
        case .startBuild(let start):
            guard scenario != .lostReply else { return nil }
            answer.askID = start.askID
            answer.door = start.ideaID.isEmpty ? "x_post" : "idea"
            answer.sourceID = start.ideaID.isEmpty ? start.xPostID : start.ideaID
            answer.note = start.note
            answer.projectID = start.projectID
            answer.agent = scenario == .unconfirmed ? "codex" : start.agent
            answer.deviceID = record.deviceID
            answer.state = "starting"
            answer.createdMs = 2
            return .ask(answer)
        case .listAsks:
            if scenario == .refused { return A1501Host.error(.invalidArgument, "Private error") }
            var live = answer
            live.state = "started"
            live.workspaceID = workspace
            live.chatID = tab
            switch scenario {
            case .starting: live.state = "starting"
            case .failed: live.state = "failed"
            case .wrongProject: live.projectID = BastionID.make()
            case .wrongAgent: live.agent = "codex"
            case .source: live.sourceID = BastionID.make()
            case .missingChat: live.chatID = ""
            default: break
            }
            return .asks(.with { $0.asks = scenario == .duplicateAsk ? [live, live] : [live] })
        default: return A1803Host.samples(body)
        }
    }
    await ideas.refresh()
    await store.refreshPosts()
    let visit = A3982Visit()
    let source: BuildSource
    if scenario == .post {
        let post = try #require(store.posts.first)
        source = .xPost(post.id)
        visit.path = [.post(post.id)]
    } else {
        source = .idea(saved.ideaID)
        if scenario != .idea { visit.path = [.idea(saved.ideaID)] }
    }
    let receipt = PhoneBuildReceipt(model: model, ideas: ideas, visit: { (visit.id, visit.path) }, openChat: { row, id in
        #expect(row.recordID == record.id && row.workspace.id == workspace)
        visit.opened.append(id)
    })
    let request = BuildRequest(source: source, projectID: project, agent: "claude", note: "Keep the changes local.",
                               version: store.buildVersion, projectName: "bastion")
    func start(_ id: String) async throws {
        try await BuildStartedNote.start(request, id, choices: store.buildChoices, receipt: receipt, in: visit.binding) {
            try await store.startBuild(request, askID: id)
        }
    }
    if scenario == .lostReply {
        await #expect(throws: ConnectionError.stopped) { try await start(askID) }
        #expect(visit.shown == nil && visit.opened.isEmpty)
        return
    }
    try await start(askID)
    let note = try #require(visit.shown)
    #expect(note.askID == askID && note.project == "bastion" && visit.opened.isEmpty)
    #expect(server.commands.count(where: { if case .startBuild = $0 { true } else { false } }) == 1)
    #expect(server.commands.allSatisfy { if case .listAsks = $0 { false } else { true } })
    if scenario == .unconfirmed {
        #expect(note.receipt == nil && note.message?.contains("Asks") == true)
        return
    }
    #expect(note.receipt != nil)
    server.holds = { if case .listAsks = $0 { true } else { false } }
    let checking = Task { await receipt.open(note, in: visit.binding) }
    await phoneEventually("One explicit read") { server.waiting == 1 }
    await receipt.open(note, in: visit.binding)
    #expect(server.waiting == 1 && visit.shown?.checking == true && visit.opened.isEmpty)
    switch scenario {
    case .changedHost:
        store.selectHost(nil)
        store.selectHost(record.id)
    case .generation:
        model.modelListsConnection[record.id, default: 0] += 1
    case .reselected:
        visit.id = UUID()
    case .left:
        visit.path = [.idea(BastionID.make())]
    case .changedIdea:
        saved.editedMs += 1
        await ideas.refresh()
    case .refresh:
        server.holds = { _ in false }
        let prior = server.answer
        var known = answer
        known.state = "started"
        known.workspaceID = workspace
        known.chatID = first.chatID
        server.answer = { _ in .asks(.with { $0.asks = [known] }) }
        await store.refreshAsks()
        server.answer = prior
    case .replaced:
        var replacement = snapshot.chats[0]
        replacement.createdMs += 1
        try await host.pushHostEvent(.with { $0.chatUpserted = replacement })
        await phoneEventually("Chat was replaced") { model.hosts.first?.work.chats.contains(replacement) == true }
    case .newerBuild:
        try await start(BastionID.make())
    default: break
    }
    server.release()
    await checking.value
    let expected = scenario == .refresh ? 2 : 1
    #expect(server.commands.count(where: { if case .listAsks = $0 { true } else { false } }) == expected)
    let reads = await host.commands.count(where: { if case .listAsks = $0 { true } else { false } })
    #expect(reads == 1)
    if scenario == .idea || scenario == .post {
        #expect(visit.opened == [tab] && visit.shown == nil)
    } else {
        #expect(visit.opened.isEmpty)
        if scenario == .newerBuild {
            #expect(visit.shown?.askID != askID && visit.shown?.receipt != nil)
        } else {
            #expect(visit.shown?.message?.contains("Asks") == true)
            #expect(visit.shown?.message?.contains("Private error") == false)
            if scenario == .starting { #expect(visit.shown?.message?.contains("Still starting") == true) }
        }
    }
}
