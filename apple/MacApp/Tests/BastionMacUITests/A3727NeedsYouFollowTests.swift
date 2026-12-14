import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3727Draw(_ scene: A3725Scene) async throws -> NeedsYouItem {
    let model = scene.model
    let group = try #require(scene.dock.view.model.group(holding: DashboardController.panelID))
    scene.dock.view.change { $0.maximize(group.id) }
    model.needsYou.uptime = { ProcessInfo.processInfo.systemUptime }
    model.page = .needsYou
    model.refresh()
    let id = NeedsYouKey.item(scene.hostID, "c-ask")
    model.pickNeedsYou(id)
    try await a923Until("the original followed card is visible and armed") {
        scene.dock.root.layoutSubtreeIfNeeded()
        guard let item = model.needsYouFront, item.id == id, item.follow != nil, let key = item.frontKey else { return false }
        return model.needsYouArmed(key, card: item.frontCard)
    }
    return try #require(model.needsYouFront)
}

@MainActor @Test func a3727_anExistingBackgroundQuestionCanBeDeniedOnceFromNeedsYou() async throws {
    try await a3725Scene { scene in
        let watched = await scene.wire.host.subscribed
        let item = try await a3727Draw(scene)
        let deny = NeedsYouAction.approval(requestID: "ask", .decision(.deny))
        #expect(item.before == nil && item.said.isEmpty && item.approval?.requestID == "ask")
        #expect(scene.chat.slots["c-ask"] == nil)
        #expect(item.offers(deny, as: item))
        try #require(scene.model.perform(deny, for: item))
        #expect(!scene.model.perform(deny, for: item))
        try await a923Until("the followed answer reached the host") { await scene.wire.requests() == ["ask"] }
        let sent = await scene.wire.host.commands
        #expect(sent.first?.answerApproval.decision == .deny && sent.first?.answerApproval.chatID == "c-ask")
        #expect(await scene.wire.host.subscribed == watched)
        let view = scene.dashboard.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3727-question.png")
    }
}

@MainActor @Test func a3727_theQueueRejectsAHiddenPageAndAResolvedRequest() async throws {
    try await a3725Scene { scene in
        let item = try await a3727Draw(scene)
        let key = try #require(item.frontKey)
        let allow = NeedsYouAction.approval(requestID: "ask", .decision(.allowOnce))
        try #require(scene.model.perform(allow, for: item))
        scene.model.page = .agents
        try await a923Until("the old consent is released") { !scene.model.needsYouAnswer(key).sending }
        #expect(await scene.wire.requests().isEmpty)
        try await scene.send(nil, seq: 2)
        scene.model.page = .needsYou
        scene.model.refresh()
        #expect(!scene.model.perform(allow, for: item))
        #expect(scene.model.state.asks.first(where: { $0.id == item.id })?.follow == nil)
        #expect(await scene.wire.requests().isEmpty)
    }
}
