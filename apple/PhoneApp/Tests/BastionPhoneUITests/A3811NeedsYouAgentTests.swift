import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3811_failedRunRequiresTheOriginalWatchedSessionAndExactMac() async throws {
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let studio = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].agent = "claude"
    snapshot.agents = [.with { $0.agentID = "claude"; $0.name = "Claude"; $0.kind = .claude }]
    var reset = phoneSession()
    reset.chat = snapshot.chats[0]
    await home.set(snapshot: snapshot)
    await studio.set(snapshot: snapshot)
    await studio.set(session: reset, for: reset.chat.chatID)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let first = try await pairedRecord(id: "home", name: "Mac", host: home, keys: keys)
    let second = try await pairedRecord(id: "studio", name: "Mac", url: url, host: studio, keys: keys)
    try folder.records.save([first, second])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0 == url ? studio : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("two ready hosts") {
        model.hosts.count == 2 && model.hosts.allSatisfy { $0.work.chats.count == 1 && !$0.catchingUp && $0.state == .ready }
    }
    let id = reset.chat.chatID
    model.watchChat(id, on: second.id)
    await phoneEventually("original watched session") { model.chat?.state.chat.chatID == id && !model.chatCatchingUp }
    let read = BNAgentEvent.with {
        $0.seq = 1
        $0.turnID = "current"
        $0.itemID = "read"
        $0.itemCompleted.item = .with {
            $0.itemID = "read"
            $0.kind = .toolCall
            $0.status = .failed
            $0.toolKind = .read
            $0.name = "Read"
        }
    }
    try await studio.pushSessionEvent(read, chat: id)
    let failed = try #require(phoneTurn("current", from: 1, status: .failed).last)
    try await studio.pushSessionEvent(failed, chat: id)
    var chat = reset.chat
    chat.lastSeq = failed.seq
    try await studio.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("confirmed failure") { NeedsYouSteps.current(in: model) != nil }
    let run = try #require(NeedsYouSteps.current(in: model))
    let watches = await studio.subscribes
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    let needs = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: .init(), now: Date())
    let dashboard = PhoneHomeValues.of(rows: rows, needsYou: needs, machines: [], hosts: model.hosts)
    let target = try #require(run.agent(in: dashboard, model: model, controls: controls))
    #expect(target.target.id.recordID == second.id && target.target.id.chatID == id)
    #expect(rows.count == 2 && rows[0].workspace.name == rows[1].workspace.name)
    var changed = dashboard
    changed.rows.removeAll { $0.recordID == second.id }
    #expect(run.agent(in: changed, model: model, controls: controls) == nil)
    changed = dashboard
    let index = try #require(changed.rows.firstIndex { $0.recordID == second.id })
    changed.rows.append(changed.rows[index])
    #expect(run.agent(in: changed, model: model, controls: controls) == nil)
    changed = dashboard
    changed.rows[index].chats[0].parentID = "absent"
    #expect(run.agent(in: changed, model: model, controls: controls) == nil)

    var opened: [PhoneChatRef] = []
    let route: NeedsYouSteps.Review = { ref, _ in opened.append(ref) }
    let perform: @MainActor (NeedsYouSteps.Review) -> Void = { run.open(in: model, review: $0) }
    #if os(macOS)
    let view = NeedsYouStepsView(run: run, review: { _, _ in Issue.record("Opened chat") },
                                 inspector: { _ in route }, perform: perform)
    let (window, root) = PhoneSnapshot.laidOutView(of: view.frame(width: 280), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "needsYou.before.agent" })
    #expect(button.press())
    #else
    perform(route)
    #endif
    #expect(opened == [run.ref])
    let generation = model.modelListsConnection[second.id, default: 0]
    model.modelListsConnection[second.id] = generation + 1
    #expect(run.agent(in: dashboard, model: model, controls: controls) == nil)
    perform(route)
    model.modelListsConnection[second.id] = generation
    chat.lastSeq += 1
    try await studio.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("the prior sequence is stale") { NeedsYouSteps.current(in: model) == nil }
    perform(route)
    #expect(run.agent(in: dashboard, model: model, controls: controls) == nil)
    #expect(opened == [run.ref])
    #expect(model.answersOnTheirWay.isEmpty && model.chatRecordID == second.id)
    #expect(await studio.subscribes == watches)
    model.unwatchChat()
    #expect(run.agent(in: dashboard, model: model, controls: controls) == nil)
}
