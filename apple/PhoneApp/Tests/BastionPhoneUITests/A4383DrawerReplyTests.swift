import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

// Hold just the preview. Host updates and the foreground watch still arrive.
private struct A4383Dialer: TransportDialer {
    let host: PhoneTestHost
    let held: A707HeldResults
    let url: URL
    var endpoint: URL? { url }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A4383Wire(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), held: held)
    }
}

private struct A4383Wire: Transport {
    let inner: PhoneTestTransport
    let held: A707HeldResults

    func send(_ frame: Data) async throws {
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
              case .command(let command)? = message.body, case .readChatPreview(let request)? = command.body
        else { return try await inner.send(frame) }
        let answer = try await inner.host.answer(inner.dial, message)
        guard var reply = answer.frames.first else { throw PhoneTestFailure("Missing preview response") }
        reply.commandResult.chatPreview.target = request
        reply.commandResult.chatPreview.replySeq = request.throughSeq
        reply.commandResult.chatPreview.line = "Review complete"
        await held.watch(command.commandID)
        guard await held.keep(try FrameCodec.encode(reply), from: inner.wire) else {
            throw PhoneTestFailure("Preview escaped the hold")
        }
    }

    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

@MainActor private struct A4383Visit {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let held: A707HeldResults
    let model: PhoneModel
    let controls: PhoneAgentControls
    let owner: PhoneDrawerGroups
    let place: PhoneDrawerPlace
    let chat: BNChat

    static func make() async throws -> Self {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let held = A707HeldResults()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in record.colorHex }, build: "test",
            makeDialer: { A4383Dialer(host: host, held: held, url: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
        let workspace = BastionID.make()
        let foreground = BastionID.make()
        var snapshot = phoneSnapshot(workspace: workspace, chat: foreground, lastSeq: 1)
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.projects[0].kind = .git
        snapshot.projects[0].organizationID = BastionID.make()
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 3
        var other = snapshot.workspaces[0]
        other.name = "Release notes"
        other.workspaceID = BastionID.make()
        other.createdMs = 4
        other.branch = "release"
        snapshot.workspaces.append(other)
        var chat = snapshot.chats[0]
        chat.workspaceID = other.workspaceID
        chat.chatID = BastionID.make()
        chat.createdMs = 5
        chat.lastSeq = 9
        snapshot.chats.append(chat)
        var third = other
        third.workspaceID = BastionID.make()
        third.name = "Documentation"
        third.branch = "docs"
        snapshot.workspaces.append(third)
        var docs = chat
        docs.workspaceID = third.workspaceID
        docs.chatID = BastionID.make()
        snapshot.chats.append(docs)
        var reset = phoneSession(chat: foreground, seq: 1)
        reset.chat = snapshot.chats[0]
        await host.set(snapshot: snapshot)
        await host.set(session: reset, for: foreground)
        model.start()
        model.setActive(true, chatID: nil)
        await phoneEventually("three workspaces") { model.hosts.first?.work.chats.count == 3 }
        model.watchChat(foreground, on: record.id)
        await phoneEventually("foreground watch") { model.chat?.chatID == foreground && !model.chatCatchingUp }
        let owner = try #require(PhoneDrawerGroups.live(model).first)
        return Self(folder: folder, host: host, held: held, model: model, controls: PhoneAgentControls(model),
                    owner: owner, place: .workspace(recordID: record.id, workspaceID: workspace, chatID: foreground), chat: chat)
    }

    var values: PhoneDrawerValues {
        PhoneDrawerValues(rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
                          place: place, groupHosts: [owner])
    }

    func replies(_ row: PhoneDrawerRow, project: PhoneRailProject? = nil) -> PhoneDrawerReply? {
        PhoneDrawerReply(row, owner: owner, place: place, project: project, model: model, controls: controls)
    }

    func requests() async -> [BNReadChatPreview] {
        await host.commands.compactMap { if case .readChatPreview(let request) = $0 { request } else { nil } }
    }
}

@MainActor @Test func a4383_singleVisitExpiresWhenAnotherChatArrivesEvenWithTheSameCursor() async throws {
    let visit = try await A4383Visit.make()
    defer { Task { await visit.model.stop(); visit.folder.remove() } }
    let chat = visit.chat
    let row = try #require(visit.values.rows.first { $0.workspace.id == chat.workspaceID })
    let current = try #require(visit.values.rows.first { $0.chats.first?.id == visit.model.chat?.chatID })
    let project = try #require(PhoneRailProject.list(visit.values, hosts: visit.model.hosts).first)
    let watches = await visit.host.subscribes
    let watched = visit.model.chat
    let source = try #require(visit.replies(row))
    let target = try #require(source.targets[chat.chatID])
    let rail = try #require(visit.replies(row, project: project))
    let scoped = try #require(rail.targets[chat.chatID])
    #expect(scoped != target)
    #expect(visit.replies(current) == nil)
    let values = visit.values
    func projected(_ contents: PhoneDrawerValues) -> [String: PhoneDrawerReply] {
        PhoneDrawerReply.projected(values.rows, in: contents, project: project, model: visit.model, controls: visit.controls)
    }
    let batch = projected(values)
    #expect(batch.count == 2 && batch[current.id] == nil && batch[row.id]?.targets[chat.chatID] == scoped)
    var duplicate = values
    duplicate.rows.append(row)
    #expect(projected(duplicate)[row.id] == nil)
    duplicate = values
    duplicate.groupHosts.append(visit.owner)
    #expect(projected(duplicate).isEmpty)
    #expect(await source.read(scoped) { true } == nil)
    #expect(await rail.read(scoped) { false } == nil)
    #expect(await visit.requests().isEmpty)

    let pending = Task { await rail.read(scoped) { true } }
    await phoneEventually("one held preview") { await visit.held.count == 1 }
    var second = chat
    second.chatID = BastionID.make()
    second.createdMs += 1
    try await visit.host.pushHostEvent(.with { $0.chatUpserted = second })
    await phoneEventually("second chat invalidates the old row") { visit.replies(row) == nil }
    try await visit.held.releaseFirst()
    #expect(await pending.value == nil)
    #expect(await source.read(target) { true } == nil)
    let multi = try #require(visit.values.rows.first { $0.id == row.id })
    let expanded = try #require(visit.replies(multi, project: project))
    #expect(expanded.targets.count == 2 && expanded.targets[chat.chatID] != scoped)
    #expect(await expanded.read(scoped) { true } == nil)
    let expected = try #require(BNChatPreview.request(for: chat))
    #expect(await visit.requests() == [expected])
    #expect(await visit.host.subscribes == watches)
    #expect(visit.model.chat === watched)
}

#if os(macOS)
@MainActor @Test(arguments: [false, true])
func a4383_narrowDrawerPreviewIsExplicitAndCannotSurviveAnApproval(inProject: Bool) async throws {
    let visit = try await A4383Visit.make()
    defer { Task { await visit.model.stop(); visit.folder.remove() } }
    let watches = await visit.host.subscribes
    let facts = visit.model.chatFacts
    let row = try #require(visit.values.rows.first { $0.workspace.id == visit.chat.workspaceID })
    let panel = try #require(PhoneRailProject.list(visit.values, hosts: visit.model.hosts).first)
    let project = inProject ? panel : nil
    let source = try #require(visit.replies(row, project: project))
    let target = try #require(source.targets[visit.chat.chatID])
    let values = visit.values
    var opened: [String] = []
    var batches: [Int] = []
    let actions = PhoneDrawerActions(openWorkspace: { workspace, _ in opened.append(workspace.id) }, replies: { rows in
        batches.append(rows.count)
        return PhoneDrawerReply.projected(rows, in: values, project: project, model: visit.model, controls: visit.controls)
    })
    let width = inProject ? PhoneTheme.Rail.full - PhoneTheme.Rail.width : PhoneTheme.Drawer.width
    let drawer = PhoneDrawer(values: values, actions: actions, project: project)
        .environment(\.scenePhase, .active)
        .frame(width: width)
    let (window, view) = PhoneSnapshot.laidOutView(of: drawer, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    let button = "drawer.reply." + visit.chat.chatID
    let workspace = "drawer.workspace." + row.recordID + "." + row.workspace.id
    let control = try #require(node(button))
    #expect(control.object.accessibilityLabel?()?.contains("Preview recorded reply, Release notes") == true)
    let primary = try #require(node(workspace))
    let previewFrame = try #require(control.object.accessibilityFrame?())
    let rowFrame = try #require(primary.object.accessibilityFrame?())
    #expect(previewFrame.width > 0 && rowFrame.width > 0 && !previewFrame.intersects(rowFrame))
    #expect(previewFrame.union(rowFrame).width <= width)
    #expect(node("drawer.chat." + visit.chat.chatID) == nil)
    #expect(!batches.isEmpty && batches.allSatisfy { $0 == values.rows.count })
    #expect(await visit.requests().isEmpty)
    try #require(control.press())
    await phoneEventually("preview requested by tap") { await visit.held.count == 1 }
    #expect(batches.contains(1))
    try await visit.held.releaseFirst()
    await phoneEventually("recorded reply is visible") {
        node("drawer.reply.line") != nil || node("drawer.reply.error") != nil || node("drawer.reply.empty") != nil
    }
    try #require(node("drawer.reply.error") == nil && node("drawer.reply.empty") == nil)
    let line = try #require(node("drawer.reply.line")?.object)
    let value: (() -> Any?)? = line.accessibilityValue
    let text = line.accessibilityLabel?() ?? ""
    let spoken = text.isEmpty ? value?() as? String : text
    #expect(spoken?.contains("Review complete") == true)
    #expect(node(button)?.object.accessibilityLabel?()?.contains("Hide preview") == true)
    #expect(opened.isEmpty && visit.model.chatFacts[visit.chat.chatID] == facts[visit.chat.chatID])
    var pending = visit.chat
    pending.pendingApprovals = 1
    pending.state = .requiresAction
    try await visit.host.pushHostEvent(.with { $0.chatUpserted = pending })
    await phoneEventually("approval clears the line and the action") { node(button) == nil && node("drawer.reply.line") == nil }
    #expect(await source.read(target) { true } == nil)
    #expect(await visit.requests().count == 1)
    #expect(await visit.host.subscribes == watches)
    let answers = await visit.host.commands.filter { if case .answerApproval = $0 { true } else { false } }
    #expect(answers.isEmpty)
    #expect(node(workspace)?.press() == true)
    #expect(opened == [row.id])
}
#endif
