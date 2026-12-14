import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3861Visit {
    var displayed = true
}

@MainActor @Test func a3861_reviewIsBoundToOneApprovalAndOnePublishedCursor() async throws {
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].lastSeq = 5
    snapshot.chats[0].pendingApprovals = 1
    snapshot.chats[0].state = .requiresAction
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("published approval") {
        guard let host = model.hosts.first else { return false }
        return host.state == .ready && !host.catchingUp && host.work.chats.first?.pendingApprovals == 1
    }
    let subscriptions = await setup.host.subscribes
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 1, machines: [])
    let row = try #require(rows.first)
    let ask = NeedsYouAsk(recordID: row.recordID, workspaceID: row.workspace.id, chatID: snapshot.chats[0].chatID,
                          workspace: snapshot.workspaces[0].label, chat: "", line: "", age: "now", machine: .home)
    let request = BNApprovalRequested.with {
        $0.requestID = "checking"
        $0.toolName = "Bash"
        $0.options = [.allowOnce, .deny]
        $0.inputJson = #"{"command":"swift test"}"#
    }
    let target = try #require(NeedsYouCommandTarget.current(ask, model: model))
    let card = try #require(NeedsYouApproval(request, for: target))
    let visit = A3861Visit()
    func review(_ question: NeedsYouAsk) -> PhoneAgentTurnsSource? {
        card.recentSource(for: question, in: home, model: model, controls: controls) { visit.displayed }
    }
    let source = try #require(review(ask))
    let selected = try #require(source.recentTarget())
    #expect(selected.chat == snapshot.chats[0])
    var unrelated = ask
    unrelated.chatID = BastionID.make()
    #expect(review(unrelated) == nil)
    visit.displayed = false
    #expect(source.recentTarget() == nil && review(ask) == nil)
    #expect(await source.recentCalls(selected) { true } == nil)
    visit.displayed = true
    var replacement = snapshot.chats[0]
    replacement.lastSeq += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = replacement })
    await phoneEventually("new sequence arrived") {
        model.hosts.first?.work.chats.first?.lastSeq == replacement.lastSeq
    }
    #expect(source.recentTarget() == nil && review(ask) == nil)
    #expect(await source.recentCalls(selected) { true } == nil)
    #expect(await setup.host.subscribes == subscriptions)
    #expect(model.chat == nil)
    let extra = await setup.host.commands.filter {
        switch $0 {
        case .readRecentTools, .answerApproval: true
        default: false
        }
    }
    #expect(extra.isEmpty)
}
